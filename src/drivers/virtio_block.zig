//! VirtIO 1.2 Block MMIO moderno, 512 B, una petición en vuelo.
//! Una página DMA, sin DMA de usuario ni acceso a discos físicos.
const cpu = @import("../arch/aarch64/cpu.zig");
const std = @import("std");
const uart = @import("pl011.zig");

pub const sector_size = 512;
pub const Sector = [sector_size]u8;
const n = 4;
const Desc = extern struct { addr: u64, len: u32, flags: u16, next: u16 };
const Avail = extern struct { flags: u16, idx: u16, ring: [n]u16 };
const UsedEntry = extern struct { id: u32, len: u32 };
const Used = extern struct { flags: u16, idx: u16, ring: [n]UsedEntry };
const Header = extern struct { kind: u32, reserved: u32 = 0, sector: u64 };
const poll_budget = 20_000_000;
comptime {
    if (@sizeOf(Desc) != 16 or @sizeOf(Avail) != 12 or @sizeOf(Used) != 36 or @sizeOf(Header) != 16)
        @compileError("layout block");
}
fn reg(base: usize, offset: usize) *volatile u32 {
    return @ptrFromInt(base + offset);
}
pub fn find() !usize {
    var found: ?usize = null;
    for (0..32) |i| {
        const base = 0x0a000000 + i * 0x200;
        if (reg(base, 0).* != 0x74726976 or reg(base, 8).* != 2) continue;
        if (reg(base, 4).* != 2) return error.LegacyBlock;
        if (found != null) return error.MultipleBlock;
        found = base;
    }
    return found orelse error.NoBlock;
}
pub const Block = struct {
    base: usize,
    dma: u64,
    capacity: u64 = 0,
    read_only: bool = false,
    has_flush: bool = false,
    ready: bool = false,
    reads: u64 = 0,
    writes: u64 = 0,
    flushes: u64 = 0,
    fn read(b: *const Block, off: usize) u32 {
        return reg(b.base, off).*;
    }
    fn write(b: *const Block, off: usize, value: u32) void {
        reg(b.base, off).* = value;
    }
    fn address(b: *const Block, off: usize, value: u64) void {
        b.write(off, @truncate(value));
        b.write(off + 4, @truncate(value >> 32));
    }
    fn desc(b: *const Block) *volatile [n]Desc {
        return @ptrFromInt(b.dma);
    }
    fn avail(b: *const Block) *volatile Avail {
        return @ptrFromInt(b.dma + 64);
    }
    fn used(b: *const Block) *volatile Used {
        return @ptrFromInt(b.dma + 80);
    }
    fn data(b: *const Block) *Sector {
        return @ptrFromInt(b.dma + 512);
    }
    fn status(b: *const Block) *volatile u8 {
        return @ptrFromInt(b.dma + 1024);
    }
    pub fn reset(b: *Block) !void {
        b.write(0x70, 0);
        cpu.nano_dsb();
        for (0..poll_budget) |_| {
            if (b.read(0x70) == 0) {
                b.ready = false;
                return;
            }
        }
        return error.BlockResetTimeout;
    }
    pub fn configure(b: *Block) !void {
        try b.reset();
        b.write(0x70, 1);
        b.write(0x70, 3);
        b.write(0x14, 0);
        const low = b.read(0x10);
        b.read_only = low & (1 << 5) != 0;
        b.has_flush = low & (1 << 9) != 0;
        if (!b.read_only and !b.has_flush) return error.BlockNoFlush;
        b.write(0x14, 1);
        if (b.read(0x10) & 1 == 0) return error.BlockVersion;
        b.write(0x24, 0);
        b.write(0x20, low & ((1 << 5) | (1 << 9)));
        b.write(0x24, 1);
        b.write(0x20, 1);
        b.write(0x70, 11);
        if (b.read(0x70) & 8 == 0) return error.BlockFeatures;
        b.write(0x30, 0);
        if (b.read(0x34) < n or b.read(0x44) != 0) return error.BlockQueue;
        const memory: *[4096]u8 = @ptrFromInt(b.dma);
        @memset(memory, 0);
        b.avail().flags = 1;
        b.write(0x38, n);
        b.address(0x80, b.dma);
        b.address(0x90, b.dma + 64);
        b.address(0xa0, b.dma + 80);
        cpu.nano_dsb();
        b.write(0x44, 1);
        b.write(0x70, 15);
        if (b.read(0x70) & 15 != 15 or b.read(0x70) & 0xc0 != 0) return error.BlockNotReady;
        for (0..32) |_| {
            const generation = b.read(0xfc);
            const lo = b.read(0x100);
            const hi = b.read(0x104);
            cpu.nano_dsb();
            if (generation == b.read(0xfc)) {
                b.capacity = @as(u64, hi) << 32 | lo;
                if (b.capacity == 0) return error.BlockCapacity;
                b.ready = true;
                return;
            }
        }
        return error.BlockConfigChanged;
    }
    fn request(b: *Block, kind: u32, lba: u64) !void {
        if (!b.ready or b.read(0x70) & 0xc0 != 0) return error.BlockNotReady;
        const old = b.avail().idx;
        if (b.used().idx != old) {
            b.ready = false;
            return error.BlockOutstanding;
        }
        const hdr: *Header = @ptrFromInt(b.dma + 128);
        hdr.* = .{ .kind = kind, .sector = lba };
        b.status().* = 0xff;
        const status_idx: u16 = if (kind == 4) 1 else 2;
        b.desc()[0] = .{ .addr = b.dma + 128, .len = 16, .flags = 1, .next = 1 };
        if (kind != 4) b.desc()[1] = .{ .addr = b.dma + 512, .len = 512, .flags = if (kind == 0) 3 else 1, .next = 2 };
        b.desc()[status_idx] = .{ .addr = b.dma + 1024, .len = 1, .flags = 2, .next = 0 };
        b.avail().ring[old % n] = 0;
        cpu.nano_dsb();
        const next = old +% 1;
        b.avail().idx = next;
        cpu.nano_dsb();
        b.write(0x50, 0);
        // Tras publicación, cualquier fallo de transporte prohíbe reutilizar DMA
        // hasta reset confirmado; errores de estado completados también son fail-stop.
        errdefer |err| {
            b.ready = false;
            uart.write("BLOCK: request failed kind="); uart.writeDecimal(kind);
            uart.write(" reason="); uart.write(@errorName(err)); uart.write("\n");
        }
        // Un límite de iteraciones no equivale a un plazo: FLUSH puede
        // esperar a I/O del host mientras TCG ejecuta millones de vueltas.
        // Leer el contador cada 256 consultas para acotar tanto Small como Debug.
        const start = cpu.nano_timer_counter();
        const limit = cpu.nano_timer_frequency() * 3;
        var probe: u8 = 0;
        while (b.used().idx == old) : (probe +%= 1) {
            if (probe == 0 and cpu.nano_timer_counter() -% start >= limit)
                return error.BlockTimeout;
        }
        cpu.nano_dsb();
        if (b.used().idx != next) return error.BlockUsedIndex;
        const entry = b.used().ring[old % n];
        if (entry.id != 0 or entry.len != @as(u32, if (kind == 0) 513 else 1)) return error.BlockReply;
        if (b.status().* != 0) return error.BlockIo;
        const irq = b.read(0x60) & 3;
        if (irq != 0) b.write(0x64, irq);
    }
    pub fn readSector(b: *Block, lba: u64, dest: *Sector) !void {
        if (lba >= b.capacity) return error.OutOfRange;
        try b.request(0, lba);
        dest.* = b.data().*;
        b.reads += 1;
    }
    pub fn writeSector(b: *Block, lba: u64, src: *const Sector) !void {
        if (lba >= b.capacity) return error.OutOfRange;
        if (b.read_only) return error.AccessDenied;
        // No escribir la página DMA tras un timeout: podría seguir en vuelo.
        if (!b.ready or b.used().idx != b.avail().idx) return error.BlockNotReady;
        b.data().* = src.*;
        try b.request(1, lba);
        b.writes += 1;
    }
    pub fn flush(b: *Block) !void {
        if (b.read_only or !b.has_flush) return error.AccessDenied;
        try b.request(4, 0);
        b.flushes += 1;
    }
};
