//! ABI experimental de dibujo: validar el lote completo antes de modificar píxeles.
const std = @import("std");
pub const width = 320;
pub const height = 240;
pub const max_batch = 16;
pub const Command = extern struct { x: u16, y: u16, w: u16, h: u16, color: u32, reserved: u32 = 0 };
comptime {
    if (@sizeOf(Command) != 16) @compileError("desktop ABI");
}
pub fn valid(commands: []const Command) bool {
    if (commands.len == 0 or commands.len > max_batch) return false;
    var pixels: u32 = 0;
    for (commands) |c| {
        if (c.w == 0 or c.h == 0 or @as(u32, c.x) + c.w > width or @as(u32, c.y) + c.h > height or
            c.color > 0xffffff or c.reserved != 0) return false;
        pixels += @as(u32, c.w) * c.h;
        if (pixels > width * height * 2) return false;
    }
    return true;
}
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
    bad = full;
    bad.reserved = 1;
    try t.expect(!valid(&.{bad}));
    bad = full;
    bad.color = 0x1000000;
    try t.expect(!valid(&.{bad}));
}
