//! Calculadora de enteros de 64 bits. Un desbordamiento o dividir por cero es un error
//! visible, nunca un resultado falso.
const disk = @import("disk.zig");
const draw = @import("draw.zig");
const main = @import("main.zig");

const keys = "789/456*123-C0=+";
const faces = [4]*const [16]u8{ "7    8    9    /", "4    5    6    *", "1    2    3    -", "C    0    =    +" };
const left = 4;
const cell = 30; // cinco letras: así una fila entera es un solo texto
const tall = 17;
const gap = 3;
const top = 34;

pub fn press(c: u8) void {
    const s = disk.session;
    if (c == 'C' or s.failed != 0) clear();
    switch (c) {
        '0'...'9' => {
            if (s.fresh != 0) s.entry = 0;
            s.fresh = 0;
            const ten = @mulWithOverflow(s.entry, 10);
            const sum = @addWithOverflow(ten[0], c - '0');
            if (ten[1] | sum[1] != 0) return; // la cifra no cabe: se ignora
            s.entry = sum[0];
        },
        '+', '-', '*', '/', '=', '\n' => {
            // Dos operadores seguidos: vale el último.
            if (s.fresh == 0 or c == '=' or c == '\n') apply();
            s.operator = c;
            s.fresh = 1;
        },
        else => {},
    }
    const o = main.origin(.calc);
    main.damage(draw.rect(o.x, o.y + 14, o.x + 125, o.y + top - 2));
    main.touched();
}
fn clear() void {
    const s = disk.session;
    s.total = 0;
    s.entry = 0;
    s.operator = 0;
    s.fresh = 0;
    s.failed = 0;
}
fn apply() void {
    const s = disk.session;
    const a = s.total;
    const b = s.entry;
    const r: struct { i64, u1 } = switch (s.operator) {
        '+' => @addWithOverflow(a, b),
        '-' => @subWithOverflow(a, b),
        '*' => @mulWithOverflow(a, b),
        '/' => if (b == 0 or (b == -1 and a == @import("std").math.minInt(i64))) .{ 0, 1 } else .{ @divTrunc(a, b), 0 },
        else => .{ b, 0 },
    };
    s.total = r[0];
    s.entry = r[0];
    s.failed = r[1];
}
pub fn click(x: i32, y: i32) void {
    const column = @divFloor(x - left, cell);
    const row = @divFloor(y - top, tall);
    if (column < 0 or column > 3 or row < 0 or row > 3) return;
    press(keys[@intCast(row * 4 + column)]);
}

/// Escribe un número que acaba en `right`.
pub fn number(right: i32, y: i32, value: i64, paper: draw.Solid) linksection(".text.gap") void {
    var digits: [20]u8 = undefined;
    var at: usize = digits.len;
    var v = @abs(value);
    while (true) {
        at -= 1;
        digits[at] = '0' + @as(u8, @intCast(v % 10));
        v /= 10;
        if (v == 0) break;
    }
    if (value < 0) {
        at -= 1;
        digits[at] = '-';
    }
    draw.text(right - @as(i32, @intCast((digits.len - at) * 6)), y, digits[at..], 0xe8eef5, paper);
}
pub fn paint(x: i32, y: i32) void {
    const s = disk.session;
    if (draw.touches(draw.clip, draw.rect(x, y + 20, x + 125, y + 27))) {
        if (s.failed != 0) {
            draw.text(x + 80, y + 20, "ERROR", 0xe8eef5, .panel);
        } else number(x + 121, y + 20, s.entry, .panel);
    }
    // Una franja y un texto por fila, y tres huecos de arriba abajo que separan las teclas.
    for (faces, 0..) |face, i| {
        const by = y + top + @as(i32, @intCast(i * tall));
        draw.fill(draw.rect(x + left, by, x + left + 4 * cell - gap, by + tall - gap), .dim);
        draw.text(x + left + 11, by + 4, face, 0xe8eef5, .dim);
    }
    for (1..4) |i| {
        const bx = x + left + @as(i32, @intCast(i * cell));
        draw.fill(draw.rect(bx - gap, y + top, bx, y + top + 4 * tall - gap), .panel);
    }
}
