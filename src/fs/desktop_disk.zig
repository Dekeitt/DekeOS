//! Propietario exclusivo del disco gráfico. No publicar DMA a EL0.
const block = @import("../drivers/virtio_block.zig");
const physical = @import("../memory/physical.zig");
const virtual = @import("../memory/virtual.zig");
const proc = @import("../user/process.zig");
const cpu = @import("../arch/aarch64/cpu.zig");

pub const Owner = struct {
    dev: block.Block,
    live: bool = true,
    pub fn open() !Owner {
        if (!cpu.irqsMasked()) return error.DiskIrqState;
        const base = try block.find();
        const dma = physical.allocator.allocate() orelse return error.DiskRam;
        var safe = true;
        errdefer if (safe) physical.allocator.free(dma) catch unreachable;
        if (!virtual.isWritableIdentityFrame(dma)) return error.DiskFrame;
        try proc.denied(dma);
        try proc.denied(base);
        var dev = block.Block{.base=base,.dma=dma};
        safe = false;
        errdefer if (dev.reset()) |_| {
            scrub(dma);
            safe = true;
        } else |_| {}; // fail-stop, no reutilizar DMA sin reset
        try dev.configure();
        return .{.dev=dev};
    }
    pub fn close(owner: *Owner) !void {
        if (!owner.live) return;
        if (!cpu.irqsMasked()) return error.DiskIrqState;
        try owner.dev.reset();
        scrub(owner.dev.dma);
        try physical.allocator.free(owner.dev.dma);
        owner.live = false;
    }
};
fn scrub(pa: u64) void {
    const bytes: *[4096]u8 = @ptrFromInt(pa);
    @memset(bytes,0);
}
