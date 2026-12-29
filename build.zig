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
}
