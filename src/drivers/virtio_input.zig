//! VirtIO input moderno: eventq0 de 32 entradas, DMA en `dma_bytes` contiguos.
const options = @import("boot_options");
const cpu = @import("../arch/aarch64/cpu.zig");

pub const Event = extern struct { kind: u16, code: u16, value: i32 };
const n = 32;
const events_offset = 1024;
/// Memoria que comparte con el dispositivo, alineada a 16 y dentro de una página.
pub const dma_bytes = events_offset + n * @sizeOf(Event);
const Desc = extern struct { addr: u64, len: u32, flags: u16, next: u16 };
const Avail = extern struct { flags: u16, idx: u16, ring: [n]u16 };
const UsedEntry = extern struct { id: u32, len: u32 };
const Used = extern struct { flags: u16, idx: u16, ring: [n]UsedEntry };
comptime {
    if (@sizeOf(Event) != 8 or @sizeOf(Desc) != 16 or @sizeOf(Avail) != 68 or @sizeOf(Used) != 260)
        @compileError("layout input");
}
fn reg(base: usize, offset: usize) *volatile u32 {
    return @ptrFromInt(base + offset);
}
fn byte(base: usize, offset: usize) *volatile u8 {
    return @ptrFromInt(base + offset);
}
fn supports(base: usize, kind: u8, code: usize) bool {
    byte(base, 0x100).* = 0x11;
    byte(base, 0x101).* = kind;
    cpu.nano_dsb();
    const size = byte(base, 0x102).*;
    if (size > 128 or code / 8 >= size) return false;
    return byte(base, 0x108 + code / 8).* & (@as(u8, 1) << @as(u3, @truncate(code))) != 0;
}
pub const Devices = struct { keyboard: usize, mouse: usize };
pub fn find() !Devices {
    var keyboard: ?usize = null;
    var mouse: ?usize = null;
    for (0..32) |i| {
        const base = 0x0a000000 + i * 0x200;
        if (reg(base, 0).* != 0x74726976 or reg(base, 8).* != 18) continue;
        if (reg(base, 4).* != 2) return error.LegacyInput;
        if (supports(base, 2, 0) and supports(base, 2, 1) and supports(base, 1, 272)) {
            if (mouse != null) return error.MultipleMouse;
            mouse = base;
        } else if (supports(base, 1, 1) and supports(base, 1, 15) and supports(base, 1, 28)) {
            if (keyboard != null) return error.MultipleKeyboard;
            keyboard = base;
        }
    }
    return .{ .keyboard = keyboard orelse return error.NoKeyboard, .mouse = mouse orelse return error.NoMouse };
}
pub const Input = struct {
    base: usize,
    dma: u64,
    consumed: u16 = 0,
    fn write(s: *const Input, offset: usize, value: u32) void {
        reg(s.base, offset).* = value;
    }
    fn read(s: *const Input, offset: usize) u32 {
        return reg(s.base, offset).*;
    }
    fn address(s: *const Input, offset: usize, value: u64) void {
        s.write(offset, @truncate(value));
        s.write(offset + 4, @truncate(value >> 32));
    }
    fn avail(s: *const Input) *volatile Avail {
        return @ptrFromInt(s.dma + 512);
    }
    fn used(s: *const Input) *volatile Used {
        return @ptrFromInt(s.dma + 584);
    }
    fn events(s: *const Input) *volatile [n]Event {
        return @ptrFromInt(s.dma + events_offset);
    }
    pub fn reset(s: *Input) !void {
        s.write(0x70, 0);
        cpu.nano_dsb();
        for (0..20_000_000) |_| {
            if (s.read(0x70) == 0) return;
        }
        return error.InputResetTimeout;
    }
    pub fn configure(s: *Input) !void {
        try s.reset();
        s.write(0x70, 1);
        s.write(0x70, 3);
        s.write(0x14, 1);
        if (s.read(0x10) & 1 == 0) return error.InputVersion;
        s.write(0x24, 0);
        s.write(0x20, 0);
        s.write(0x24, 1);
        s.write(0x20, 1);
        s.write(0x70, 11);
        if (s.read(0x70) & 8 == 0) return error.InputFeatures;
        s.write(0x30, 0);
        if (s.read(0x34) < n or s.read(0x44) != 0) return error.InputQueue;
        const memory: *[dma_bytes]u8 = @ptrFromInt(s.dma);
        @memset(memory, 0);
        const desc: *volatile [n]Desc = @ptrFromInt(s.dma);
        for (0..n) |i| {
            desc[i] = .{ .addr = s.dma + events_offset + i * 8, .len = 8, .flags = 2, .next = 0 };
            s.avail().ring[i] = @intCast(i);
        }
        s.avail().flags = if (options.input_irq) 0 else 1;
        s.avail().idx = n;
        s.consumed = 0;
        s.write(0x38, n);
        s.address(0x80, s.dma);
        s.address(0x90, s.dma + 512);
        s.address(0xa0, s.dma + 584);
        cpu.nano_dsb();
        s.write(0x44, 1);
        s.write(0x70, 15);
        if (s.read(0x70) & 15 != 15 or s.read(0x70) & 0xc0 != 0) return error.InputNotReady;
        s.write(0x50, 0);
    }
    pub fn poll(s: *Input) !?Event {
        const pending = s.used().idx -% s.consumed;
        if (pending == 0) return null;
        if (pending > n) return error.InputUsedIndex;
        cpu.nano_dsb();
        const entry = s.used().ring[s.consumed % n];
        if (entry.id >= n or entry.len != 8) return error.InputUsedEntry;
        const event = s.events()[entry.id];
        s.consumed +%= 1;
        const idx = s.avail().idx;
        s.avail().ring[idx % n] = @intCast(entry.id);
        cpu.nano_dsb();
        s.avail().idx = idx +% 1;
        cpu.nano_dsb();
        s.write(0x50, 0);
        if (!options.input_irq) _ = ack(s.base);
        return event;
    }
};

/// InterruptStatus/InterruptACK (MMIO moderno). No tocar la cola en IRQ.
pub fn ack(base: usize) u32 {
    const status = reg(base, 0x60).*;
    if (status != 0) reg(base, 0x64).* = status;
    cpu.nano_dsb();
    return status;
}
