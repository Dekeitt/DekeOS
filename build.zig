const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
        .abi = .none,
        .cpu_model = .{ .explicit = &std.Target.aarch64.cpu.cortex_a53 },
    });
    const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Modo de compilación (por defecto ReleaseSmall)") orelse .ReleaseSmall;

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
    module.addAssemblyFile(b.path("src/arch/aarch64/boot.S"));
    module.addAssemblyFile(b.path("src/arch/aarch64/cpu.S"));
    module.addAssemblyFile(b.path("src/arch/aarch64/vectors.S"));

    const kernel = b.addExecutable(.{
        .name = "nano.elf",
        .root_module = module,
        .linkage = .static,
    });
    kernel.entry = .{ .symbol_name = "_start" };
    kernel.pie = false;
    kernel.link_gc_sections = true;
    kernel.link_z_max_page_size = 4096;
    kernel.setLinkerScript(b.path("src/arch/aarch64/linker.ld"));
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

    const unit = b.step("unit", "Pruebas nativas del DTB y del asignador físico");
    for ([_][]const u8{ "src/memory/fdt.zig", "src/memory/pmm.zig" }) |source| {
        const tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(source),
            .target = b.graph.host,
            .optimize = .Debug,
        }) });
        const execute = b.addRunArtifact(tests);
        unit.dependOn(&execute.step);
    }
    const test_step = b.step("test", "Validar ELF, memoria física, excepciones e IRQ");
    test_step.dependOn(unit);
    for ([_][]const u8{ "32", "64" }) |memory| {
        const smoke = b.addSystemCommand(&.{ "python3", "tests/boot_smoke.py" });
        smoke.addArtifactArg(kernel);
        smoke.addArg(memory);
        smoke.step.dependOn(&check.step);
        test_step.dependOn(&smoke.step);
    }
}
