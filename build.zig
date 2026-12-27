const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
        .abi = .none,
        .cpu_model = .{ .explicit = &std.Target.aarch64.cpu.cortex_a53 },
    });
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Modo de compilación (por defecto ReleaseSmall)") orelse .ReleaseSmall;

    const kernel = makeKernel(b, target, optimize, false);
    const probe_kernel = makeKernel(b, target, optimize, true);
    // Compilar un ELF de usuario real, independiente del kernel.
    const app = makeApp(b, target);
    const embed = b.addSystemCommand(&.{ "python3", "tests/embed_elf.py" });
    embed.addArtifactArg(app);
    probe_kernel.root_module.addAssemblyFile(embed.addOutputFileArg("process_image.S"));
    b.installArtifact(kernel);

    const run = b.addSystemCommand(&.{
        "qemu-system-aarch64",
        "-machine", "virt-8.2,virtualization=off,secure=off,gic-version=2",
        "-cpu", "cortex-a53",
        "-smp", "1",
        "-m", "32M",
        "-nic", "none",
        "-display", "none",
        "-monitor", "none",
        "-serial", "stdio",
        "-no-reboot",
        "-kernel",
    });
    run.addArtifactArg(kernel);
    b.step("run", "Arrancar NanoOS e imprimir por consola serie").dependOn(&run.step);

    const check = b.addSystemCommand(&.{ "python3", "tests/check_elf.py" });
    check.addArtifactArg(kernel);
    b.step("check", "Validar el ELF AArch64 sin ejecutar QEMU").dependOn(&check.step);

    const unit = b.step("unit", "Pruebas nativas del DTB, PMM, MMU, heap, scheduler, protocolo EL0, syscalls, ELF y VFS");
    for ([_][]const u8{ "src/memory/fdt.zig", "src/memory/pmm.zig", "src/memory/paging.zig", "src/memory/heap.zig", "src/scheduler/table.zig", "src/user/protocol.zig", "src/test_vfs.zig", "src/user/elf.zig" }) |source| {
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(source),
            .target = b.graph.host,
            .optimize = .Debug,
        }) });
        const execute = b.addRunArtifact(tests);
        unit.dependOn(&execute.step);
    }
    const test_step = b.step("test", "Validar ELF, MMU, PMM, heap, scheduler, EL0, syscalls, procesos ELF, VFS, excepciones e IRQ");
    test_step.dependOn(unit);
    const probe_check = b.addSystemCommand(&.{ "python3", "tests/check_elf.py" });
    probe_check.addArtifactArg(probe_kernel);
    const normal = b.addSystemCommand(&.{ "python3", "tests/boot_smoke.py" });
    normal.addArtifactArg(kernel);
    normal.addArgs(&.{ "32", "normal" });
    normal.step.dependOn(&check.step);
    test_step.dependOn(&normal.step);

    for ([_][]const u8{ "32", "64" }) |memory| {
        const smoke = b.addSystemCommand(&.{ "python3", "tests/boot_smoke.py" });
        smoke.addArtifactArg(probe_kernel);
        smoke.addArg(memory);
        smoke.step.dependOn(&probe_check.step);
        test_step.dependOn(&smoke.step);
    }
}

fn makeKernel(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, probes: bool) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("src/kernel.zig"),
        .target = target,
        .optimize = optimize,
        .single_threaded = true,
        .stack_protector = false,
        .stack_check = false,
        .pic = false,
        .unwind_tables = .none,
    });
    const options = b.addOptions();
    options.addOption(bool, "probes", probes);
    module.addOptions("boot_options", options);
    module.addAssemblyFile(b.path("src/arch/aarch64/boot.S"));
    module.addAssemblyFile(b.path("src/arch/aarch64/cpu.S"));
    module.addAssemblyFile(b.path("src/arch/aarch64/vectors.S"));
    if (probes) {
        module.addAssemblyFile(b.path("src/arch/aarch64/scheduler_probe.S"));
        module.addAssemblyFile(b.path("src/arch/aarch64/user_probe.S"));
    }

    const kernel = b.addExecutable(.{
        .name = if (probes) "nano-probe.elf" else "nano.elf",
        .root_module = module,
        .linkage = .static,
    });
    kernel.entry = .{ .symbol_name = "_start" };
    kernel.pie = false;
    kernel.link_gc_sections = true;
    kernel.link_z_max_page_size = 4096;
    kernel.setLinkerScript(b.path("src/arch/aarch64/linker.ld"));
    return kernel;

}


fn makeApp(b: *std.Build, target: std.Build.ResolvedTarget) *std.Build.Step.Compile {
    const module = b.createModule(.{
        .root_source_file = b.path("apps/hello/main.zig"),
        .target = target,
        .optimize = .ReleaseSmall,
        .single_threaded = true,
        .stack_check = false,
        .stack_protector = false,
        .strip = true,
        .pic = false,
        .unwind_tables = .none,
    });
    module.addAssemblyFile(b.path("apps/hello/syscall.S"));
    const app = b.addExecutable(.{
        .name = "hello.elf",
        .root_module = module,
        .linkage = .static,
    });
    app.entry = .{ .symbol_name = "_start" };
    app.pie = false;
    app.link_gc_sections = true;
    app.link_z_max_page_size = 4096;
    app.setLinkerScript(b.path("apps/hello/linker.ld"));
    b.installArtifact(app);
    return app;
}
