//! CHIP-8, la máquina virtual de 1977. El programa es la nota abierta, escrita en
//! hexadecimal. Usa la memoria del editor como la suya de 4 KiB; toda dirección se recorta
//! a ella, así que un programa roto no puede tocar nada más.
const hw = @import("hw.zig");
const disk = @import("disk.zig");
const draw = @import("draw.zig");
const main = @import("main.zig");

const memory: *align(16) [4096]u8 = disk.text[0..4096];
/// La pantalla de 64×32, al final de la memoria como en el COSMAC VIP. Un bit por punto.
const screen: *[32]u64 = @ptrCast(memory[0xf00..]);
const scale = 5;
const top = 40;
const steps = 10; // instrucciones por paso de 1/60 s

const State = extern struct {
    v: [16]u8,
    stack: [16]u16,
    pc: u16,
    i: u16,
    keys: u16, // un bit por tecla pulsada
    released: u16, // las que se han soltado desde el paso anterior
    sp: u8,
    delay: u8,
    seed: u32,
};
/// Tiene nombre para que las pruebas lo lean desde fuera.
export var chip_state: State = undefined;
const s = &chip_state;

const digits = [80]u8{
    0xf0, 0x90, 0x90, 0x90, 0xf0, 0x20, 0x60, 0x20, 0x20, 0x70, 0xf0, 0x10, 0xf0, 0x80, 0xf0, 0xf0, 0x10, 0xf0, 0x10, 0xf0,
    0x90, 0x90, 0xf0, 0x10, 0x10, 0xf0, 0x80, 0xf0, 0x10, 0xf0, 0xf0, 0x80, 0xf0, 0x90, 0xf0, 0xf0, 0x10, 0x20, 0x40, 0x40,
    0xf0, 0x90, 0xf0, 0x90, 0xf0, 0xf0, 0x90, 0xf0, 0x10, 0xf0, 0xf0, 0x90, 0xf0, 0x90, 0x90, 0xe0, 0x90, 0xe0, 0x90, 0xe0,
    0xf0, 0x80, 0x80, 0x80, 0xf0, 0xe0, 0x90, 0x90, 0x90, 0xe0, 0xf0, 0x80, 0xf0, 0x80, 0xf0, 0xf0, 0x80, 0xf0, 0x80, 0x80,
};

/// Convierte la nota en la memoria de la máquina. Un programa empieza por «#», que abre un
/// comentario hasta el final de la línea; lo que no sea una cifra hexadecimal se salta.
pub fn load() bool {
    if (disk.len == 0 or memory[0] != '#') return false;
    var n: usize = 0;
    var comment = false;
    for (0..disk.len) |from| {
        const c = memory[from];
        if (c == '#') comment = true;
        if (c == '\n') comment = false;
        const digit = switch (c) {
            '0'...'9' => c - '0',
            'a'...'f', 'A'...'F' => (c & 15) + 9,
            else => continue,
        };
        if (comment) continue;
        memory[n / 2] = if (n & 1 == 0) digit << 4 else memory[n / 2] | digit; // va por detrás de la lectura
        n += 1;
    }
    var to = memory.len;
    while (to > 0) {
        to -= 1;
        memory[to] = if (to < digits.len) digits[to] else if (to >= 0x200 and to - 0x200 < (n + 1) / 2) memory[to - 0x200] else 0;
    }
    s.* = @import("std").mem.zeroes(State);
    s.pc = 0x200;
    return true;
}

const layout = "x123qweasdzc4rfv"; // la tecla de cada cifra
pub fn key(c: u8, down: bool) void {
    for (layout, 0..) |k, i| if (k == c) {
        const bit = @as(u16, 1) << @intCast(i);
        if (down) {
            s.keys |= bit;
        } else {
            s.released |= s.keys & bit;
            s.keys &= ~bit;
        }
    };
}

pub fn tick() void {
    s.delay -|= 1;
    for (0..steps) |_| step();
    s.released = 0;
}
fn at(address: usize) *u8 {
    return &memory[address & 0xfff];
}
fn step() void {
    const op = @as(u16, at(s.pc).*) << 8 | at(s.pc +% 1).*;
    s.pc +%= 2;
    const nnn = op & 0xfff;
    const nn: u8 = @truncate(op);
    const n = op & 15;
    const v = &s.v;
    const x = &v[op >> 8 & 15];
    const y = v[op >> 4 & 15];
    const skip = switch (op >> 12) {
        0x0 => {
            if (op == 0x00e0) {
                // «volatile» para que no se convierta en un memset, que ocupa medio KiB.
                for (screen) |*row| @as(*volatile u64, row).* = 0;
                main.everything();
            }
            if (op == 0x00ee) {
                s.sp -%= 1;
                s.pc = s.stack[s.sp & 15];
            }
            return;
        },
        0x1 => {
            s.pc = nnn;
            return;
        },
        0x2 => {
            s.stack[s.sp & 15] = s.pc;
            s.sp +%= 1;
            s.pc = nnn;
            return;
        },
        0x3 => x.* == nn,
        0x4 => x.* != nn,
        0x5 => x.* == y,
        0x6 => {
            x.* = nn;
            return;
        },
        0x7 => {
            x.* +%= nn;
            return;
        },
        0x8 => return math(x, y, n),
        0x9 => x.* != y,
        0xa => {
            s.i = nnn;
            return;
        },
        0xb => {
            s.pc = nnn + v[0];
            return;
        },
        0xc => {
            s.seed = (s.seed +% hw.now()) *% 0x9e3779b1;
            x.* = @as(u8, @truncate(s.seed >> 24)) & nn;
            return;
        },
        0xd => return sprite(x.* & 63, y & 31, n),
        0xe => (s.keys >> @intCast(x.* & 15) & 1 != 0) == (nn == 0x9e),
        else => return other(x, nn, op >> 8 & 15),
    };
    if (skip) s.pc +%= 2;
}
fn math(x: *u8, y: u8, n: u16) void {
    const a = x.*;
    const r: struct { u8, u1 } = switch (n) {
        0 => .{ y, 0 },
        1 => .{ a | y, 0 },
        2 => .{ a & y, 0 },
        3 => .{ a ^ y, 0 },
        4 => @addWithOverflow(a, y),
        5 => .{ a -% y, @intFromBool(a >= y) },
        6 => .{ a >> 1, @truncate(a) },
        7 => .{ y -% a, @intFromBool(y >= a) },
        14 => .{ a << 1, @truncate(a >> 7) },
        else => return,
    };
    x.* = r[0];
    if (n > 3) s.v[15] = r[1]; // después del resultado, por si x es VF
}
fn sprite(x: u8, y: u8, n: u16) void {
    s.v[15] = 0;
    for (0..@min(n, 32 - @as(u16, y))) |i| {
        const bits = @as(u64, at(s.i + i).*) << 56 >> @intCast(x);
        const row = &screen[y + i];
        if (row.* & bits != 0) s.v[15] = 1;
        row.* ^= bits;
    }
    const px = @as(i32, x) * scale;
    const py = @as(i32, y) * scale + top;
    main.damage(draw.rect(px, py, px + 8 * scale, py + n * scale));
}
fn other(x: *u8, nn: u8, last: u16) void {
    switch (nn) {
        0x07 => x.* = s.delay,
        0x0a => if (s.released == 0) {
            s.pc -%= 2; // sigue esperando
        } else {
            x.* = @ctz(s.released);
        },
        0x15 => s.delay = x.*,
        0x1e => s.i +%= x.*,
        0x29 => s.i = (x.* & 15) * 5,
        0x33 => {
            at(s.i).* = x.* / 100;
            at(s.i + 1).* = x.* / 10 % 10;
            at(s.i + 2).* = x.* % 10;
        },
        0x55 => for (0..last + 1) |i| {
            at(s.i + i).* = s.v[i];
        },
        0x65 => for (0..last + 1) |i| {
            s.v[i] = at(s.i + i).*;
        },
        else => {}, // 0x18, el sonido: no hay
    }
}

pub fn paint() void {
    draw.fill(draw.clip, .desk);
    draw.fill(comptime draw.rect(0, top, draw.width, top + 32 * scale), .panel);
    for (screen, 0..) |row, i| {
        const y: i32 = @intCast(top + i * scale);
        var bits = row;
        while (bits != 0) {
            const from: i32 = @clz(bits);
            const to = from + @clz(~(bits << @intCast(from)));
            draw.fill(draw.rect(from * scale, y, to * scale, y + scale), .accent);
            bits = if (to == 64) 0 else bits & @as(u64, @import("std").math.maxInt(u64)) >> @intCast(to);
        }
    }
}
