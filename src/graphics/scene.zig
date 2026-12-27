//! Escena de validación original. No es aún un escritorio ni una ventana.
const raster = @import("raster.zig");
pub const width = 320;
pub const height = 240;

fn glyph(c: u8) [7]u5 {
    return switch (c) {
        'N' => .{17,25,25,21,19,19,17},
        'A' => .{14,17,17,31,17,17,17},
        'O' => .{14,17,17,17,17,17,14},
        'S' => .{15,16,16,14,1,1,30},
        'G' => .{14,17,16,23,17,17,15},
        'F' => .{31,16,16,30,16,16,16},
        'X' => .{17,17,10,4,10,17,17},
        else => .{0,0,0,0,0,0,0},
    };
}
fn text(s: *raster.Surface, x: i32, y: i32, chars: []const u8, value: u32) void {
    for (chars, 0..) |c, index| {
        for (glyph(c), 0..) |bits, row| {
            for (0..5) |col| {
                if (bits & (@as(u5, 1) << @as(u3, @intCast(4 - col))) != 0) {
                    s.fill(.{ .x = x + @as(i32, @intCast(index * 12 + col * 2)), .y = y + @as(i32, @intCast(row * 2)), .w = 2, .h = 2 }, value);
                }
            }
        }
    }
}
pub fn initial(s: *raster.Surface) void {
    s.clear(0x101a2b);
    s.fill(.{ .x = 0, .y = 0, .w = 320, .h = 48 }, 0x172b42);
    s.fill(.{ .x = 0, .y = 46, .w = 320, .h = 2 }, 0x4ce0bc);
    text(s, 16, 16, "NANOOS", 0xf0f6ff);
    text(s, 268, 16, "GFX", 0x4ce0bc);
    s.fill(.{ .x = 16, .y = 64, .w = 180, .h = 156 }, 0x21364e);
    s.fill(.{ .x = 24, .y = 72, .w = 164, .h = 140 }, 0x0d1828);
    // Una retícula y dos diagonales originales para verificar la rasterización.
    for (0..5) |i| {
        const y: i32 = @intCast(88 + i * 24);
        s.line(.{ .x = 24, .y = y }, .{ .x = 187, .y = y }, 0x21364e);
    }
    s.line(.{ .x = 24, .y = 211 }, .{ .x = 187, .y = 72 }, 0x4ce0bc);
    s.line(.{ .x = 24, .y = 72 }, .{ .x = 187, .y = 211 }, 0x8e9dfc);
    s.fill(.{ .x = 32, .y = 164, .w = 18, .h = 36 }, 0x4ce0bc);
    s.fill(.{ .x = 55, .y = 148, .w = 18, .h = 52 }, 0x4ce0bc);
    s.copy(.{ .x = 55, .y = 148, .w = 18, .h = 52 }, .{ .x = 78, .y = 148 });
    s.fill(.{ .x = 208, .y = 64, .w = 96, .h = 156 }, 0x21364e);
    s.fill(.{ .x = 216, .y = 72, .w = 80, .h = 40 }, 0x4ce0bc);
    s.fill(.{ .x = 216, .y = 120, .w = 80, .h = 40 }, 0x8e9dfc);
    s.fill(.{ .x = 216, .y = 168, .w = 80, .h = 44 }, 0xf2bc68);
    s.fill(.{ .x = -8, .y = 232, .w = 40, .h = 16 }, 0x4ce0bc);
}
pub fn update(s: *raster.Surface) void {
    s.fill(.{ .x = 216, .y = 120, .w = 80, .h = 40 }, 0x2cab85);
    s.line(.{ .x = 242, .y = 140 }, .{ .x = 252, .y = 149 }, 0xf0f6ff);
    s.line(.{ .x = 252, .y = 149 }, .{ .x = 268, .y = 130 }, 0xf0f6ff);
}
