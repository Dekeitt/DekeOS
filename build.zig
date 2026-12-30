const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .aarch64,
        .os_tag = .freestanding,
        .abi = .none,
        .cpu_model = .{ .explicit = &std.Target.aarch64.cpu.cortex_a53 },
    });
    const module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = .ReleaseSmall,
        .single_threaded = true,
        .strip = false,
        .unwind_tables = .none,
        .stack_check = false,
        .stack_protector = false,
        .pic = false,
    });
    const options = b.addOptions();
    options.addOption(bool, "pan", b.option(bool, "pan", "Desplazar moviendo la vista de la GPU") orelse true);
    module.addOptions("options", options);
    module.addAssemblyFile(b.path("src/start.S"));
    const elf = b.addExecutable(.{ .name = "dekeos.elf", .root_module = module, .linkage = .static });
    elf.setLinkerScript(b.path("src/link.ld"));
    elf.entry = .{ .symbol_name = "_start" };
    elf.link_gc_sections = true;
    elf.link_z_max_page_size = 16;
    elf.pie = false;
    b.installArtifact(elf);
    const rom = b.addObjCopy(elf.getEmittedBin(), .{ .format = .bin, .only_section = ".text" });
    b.getInstallStep().dependOn(&b.addInstallBinFile(rom.getOutput(), "dekeos.rom").step);

    for ([_][3][]const u8{
        .{ "run", "Abrir dekeOS en QEMU (guarda en dekeos.img)", "tools/run.py" },
        .{ "test", "Probarlo de extremo a extremo en QEMU", "tests/run.py" },
        .{ "count", "Contar las instrucciones que ejecuta", "tools/count.py" },
    }) |s| {
        const command = b.addSystemCommand(&.{ "python3", s[2] });
        command.stdio = .inherit;
        command.has_side_effects = true;
        command.step.dependOn(b.getInstallStep());
        b.step(s[0], s[1]).dependOn(&command.step);
    }
}
