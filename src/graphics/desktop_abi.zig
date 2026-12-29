//! ABI experimental de dibujo: validar el lote completo antes de modificar píxeles.
//!
//! Un lote son hasta 16 huecos de 16 bytes. Una orden es un rectángulo (`text` a
//! cero, como antes de H30) o un texto: el rectángulo es entonces la parte visible
//! y sus caracteres ocupan los huecos siguientes, rellenos con ceros.
const std = @import("std");
const raster = @import("raster.zig");
const font = @import("font.zig");
pub const width = 320;
pub const height = 240;
pub const max_batch = 16;
pub const max_text = 32;
pub const max_scale = 2;
/// `x`, `y`: del origen del texto a la esquina visible, ya sin glifos enteros.
pub const Text = extern struct { len: u8 = 0, scale: u8 = 0, x: u8 = 0, y: u8 = 0 };
pub const Command = extern struct { x: u16, y: u16, w: u16, h: u16, color: u32, text: Text = .{} };
comptime {
    if (@sizeOf(Command) != 16) @compileError("desktop ABI");
}
/// Huecos que ocupan los caracteres de un texto de `len` bytes.
pub fn slots(len: usize) usize {
    return (len + @sizeOf(Command) - 1) / @sizeOf(Command);
}
fn validText(c: Command, tail: []const Command) bool {
    const t = c.text;
    if (t.len == 0) return @as(u32, @bitCast(t)) == 0;
    if (t.len > max_text or slots(t.len) > tail.len or t.scale == 0 or t.scale > max_scale) return false;
    const step = @as(u32, font.advance) * t.scale;
    if (t.x >= step or @as(u32, t.x) + c.w > step * t.len or
        @as(u32, t.y) + c.h > @as(u32, font.height) * t.scale) return false;
    for (std.mem.sliceAsBytes(tail[0..slots(t.len)]), 0..) |char, i| {
        if (i < t.len) {
            if (char < ' ' or char > '~') return false;
        } else if (char != 0) return false;
    }
    return true;
}
pub fn valid(commands: []const Command) bool {
    if (commands.len == 0 or commands.len > max_batch) return false;
    var pixels: u32 = 0;
    var i: usize = 0;
    while (i < commands.len) {
        const c = commands[i];
        i += 1;
        if (c.w == 0 or c.h == 0 or @as(u32, c.x) + c.w > width or @as(u32, c.y) + c.h > height or
            c.color > 0xffffff or !validText(c, commands[i..])) return false;
        pixels += @as(u32, c.w) * c.h;
        if (pixels > width * height * 2) return false;
        i += slots(c.text.len);
    }
    return true;
}
pub const Order = struct {
    command: Command,
    chars: []const u8,
    /// Solo tras valid(): la región cabe en 320x240, el tamaño de la superficie.
    pub fn paint(order: Order, surface: *raster.Surface) void {
        order.paintPart(surface, order.region(), 0);
    }
    /// Solo `part`, no vacía y contenida en region(), en una superficie cuya
    /// primera fila es la `top` de la pantalla.
    pub fn paintPart(order: Order, surface: *raster.Surface, part: raster.Region, top: u32) void {
        const c = order.command;
        const r = raster.Region{ .x = part.x, .y = part.y - top, .w = part.w, .h = part.h };
        if (order.chars.len == 0) return surface.fillInside(r, c.color);
        surface.textInside(r, .{ .x = c.text.x + (part.x - c.x), .y = c.text.y + (part.y - c.y) }, c.text.scale, order.chars, c.color);
    }
    pub fn region(order: Order) raster.Region {
        const c = order.command;
        return .{ .x = c.x, .y = c.y, .w = c.w, .h = c.h };
    }
    /// Píxeles que escribe paint(): el área de un rectángulo, los puntos de un texto.
    pub fn pixels(order: Order) u32 {
        const c = order.command;
        if (order.chars.len == 0) return @as(u32, c.w) * c.h;
        return raster.Surface.textPixels(order.region(), .{ .x = c.text.x, .y = c.text.y }, c.text.scale, order.chars);
    }
};
/// Recorre un lote que ya pasó valid().
pub const Orders = struct {
    batch: []const Command,
    pub inline fn next(self: *Orders) ?Order {
        if (self.batch.len == 0) return null;
        const c = self.batch[0];
        const tail = self.batch[1..];
        self.batch = tail[slots(c.text.len)..];
        return .{ .command = c, .chars = std.mem.sliceAsBytes(tail)[0..c.text.len] };
    }
};
test "lote acotado y atómico" {
    const t = std.testing;
    const full = Command{ .x = 0, .y = 0, .w = width, .h = height, .color = 0xffffff };
    try t.expect(valid(&.{full, full}));
    try t.expect(!valid(&.{full, full, full}));
    try t.expect(!valid(&.{}));
    var bad = full;
    bad.x = 1;
    try t.expect(!valid(&.{full, bad}));
    for ([_][2]u16{ .{ 0, height }, .{ width, 0 }, .{ 0, 0 } }) |size| {
        bad = full;
        bad.w = size[0];
        bad.h = size[1];
        try t.expect(!valid(&.{bad}));
    }
    for ([_]Text{ .{ .scale = 1 }, .{ .x = 1 }, .{ .y = 1 }, .{ .len = 1, .scale = 1 } }) |text| {
        bad = full;
        bad.text = text;
        try t.expect(!valid(&.{bad}));
    }
    bad = full;
    bad.color = 0x1000000;
    try t.expect(!valid(&.{bad}));
}
fn slot(comptime chars: []const u8) Command {
    return @bitCast((chars ++ [_]u8{0} ** (16 - chars.len))[0..16].*);
}
test "texto: límites, relleno, huecos y recorrido" {
    const t = std.testing;
    const box = Command{ .x = 0, .y = 0, .w = 1, .h = 1, .color = 1 };
    const good = Command{ .x = 300, .y = 230, .w = 20, .h = 7, .color = 2, .text = .{ .len = 17, .scale = 1, .x = 5 } };
    const batch = [_]Command{ box, good, slot("0123456789abcdef"), slot("~"), box };
    try t.expect(valid(&batch));
    var orders = Orders{ .batch = &batch };
    try t.expectEqual(@as(usize, 0), orders.next().?.chars.len);
    try t.expectEqualStrings("0123456789abcdef~", orders.next().?.chars);
    try t.expectEqual(box, orders.next().?.command);
    try t.expect(orders.next() == null);
    // Faltan huecos, carácter no imprimible y relleno distinto de cero.
    try t.expect(!valid(batch[0..3]));
    try t.expect(!valid(&.{ good, slot("0123456789abcdef"), slot("\n") }));
    try t.expect(!valid(&.{ good, slot("0123456789abcdef"), slot("\x7f") }));
    try t.expect(!valid(&.{ good, slot("0123456789abcdef"), slot("~x") }));
    // Origen, tamaño y escala: último valor admitido y primero rechazado.
    const Case = struct { ok: bool, w: u16 = 1, h: u16 = 1, text: Text };
    for ([_]Case{
        .{ .ok = true, .text = .{ .len = 2, .scale = 1, .x = 5, .y = 6 } },
        .{ .ok = false, .text = .{ .len = 2, .scale = 1, .x = 6 } },
        .{ .ok = false, .text = .{ .len = 2, .scale = 1, .y = 7 } },
        .{ .ok = true, .w = 24, .h = 14, .text = .{ .len = 2, .scale = 2 } },
        .{ .ok = false, .w = 25, .text = .{ .len = 2, .scale = 2 } },
        .{ .ok = false, .h = 15, .text = .{ .len = 2, .scale = 2 } },
        .{ .ok = false, .w = 12, .text = .{ .len = 2, .scale = 1, .x = 1 } },
        .{ .ok = false, .text = .{ .len = 2, .scale = 0 } },
        .{ .ok = false, .text = .{ .len = 2, .scale = 3 } },
    }) |case| {
        const c = Command{ .x = 0, .y = 0, .w = case.w, .h = case.h, .color = 0, .text = case.text };
        try t.expectEqual(case.ok, valid(&.{ c, slot("ab") }));
    }
    var long = good;
    long.text.len = max_text + 1;
    try t.expect(!valid(&.{ long, slot("0123456789abcdef"), slot("0123456789abcdef"), slot("0") }));
}
