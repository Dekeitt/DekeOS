//! Rasterizador XRGB8888, independiente de MMIO/PMM y sin asignaciones.
const std = @import("std");

pub const max_side = 2048;
pub const max_stride = 4096;
pub const Point = struct { x: i32, y: i32 };
pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
pub const Region = struct {
    x: u32, y: u32, w: u32, h: u32,
    pub fn unite(a: Region, b: Region) Region {
        const x = @min(a.x, b.x);
        const y = @min(a.y, b.y);
        return .{ .x = x, .y = y, .w = @max(a.x + a.w, b.x + b.w) - x, .h = @max(a.y + a.h, b.y + b.h) - y };
    }
};
const Line = struct { x0: i64, y0: i64, x1: i64, y1: i64 };

pub const Surface = struct {
    pixels: []u32,
    width: u32,
    height: u32,
    stride: usize,
    dirty: ?Region = null,

    pub fn init(pixels: []u32, width: u32, height: u32, stride: usize) !Surface {
        if (width == 0 or height == 0 or width > max_side or height > max_side or
            stride < width or stride > max_stride) return error.InvalidGeometry;
        const count = std.math.mul(usize, stride, height) catch return error.InvalidGeometry;
        if (pixels.len < count) return error.ShortBuffer;
        return .{ .pixels = pixels[0..count], .width = width, .height = height, .stride = stride };
    }
    fn mark(self: *Surface, region: Region) void {
        self.dirty = if (self.dirty) |old| old.unite(region) else region;
    }
    pub fn clearDirty(self: *Surface) void {
        self.dirty = null;
    }
    fn color(value: u32) u32 {
        return value & 0x00ffffff;
    }
    fn offset(self: *const Surface, x: u32, y: u32) usize {
        return @as(usize, y) * self.stride + x;
    }
    fn clip(self: *const Surface, rect: Rect) ?Region {
        if (rect.w <= 0 or rect.h <= 0) return null;
        const x0 = @max(@as(i64, rect.x), 0);
        const y0 = @max(@as(i64, rect.y), 0);
        const x1 = @min(@as(i64, rect.x) + rect.w, self.width);
        const y1 = @min(@as(i64, rect.y) + rect.h, self.height);
        if (x1 <= x0 or y1 <= y0) return null;
        return .{ .x = @intCast(x0), .y = @intCast(y0), .w = @intCast(x1 - x0), .h = @intCast(y1 - y0) };
    }
    /// Fila horizontal: bloques alineados de 16 bytes. ReleaseSmall traduce
    /// @memset de u32 a un bucle por píxel, el camino más caro del relleno.
    fn span(row: []u32, value: u32) void {
        const Block = @Vector(4, u32);
        var i: usize = 0;
        while (i < row.len and @intFromPtr(&row[i]) % 16 != 0) : (i += 1) row[i] = value;
        const block: Block = @splat(value);
        while (row.len - i >= 16) : (i += 16) {
            const blocks: *[4]Block = @ptrCast(@alignCast(row[i..][0..16]));
            blocks.* = .{ block, block, block, block };
        }
        while (row.len - i >= 4) : (i += 4) {
            const single: *Block = @ptrCast(@alignCast(row[i..][0..4]));
            single.* = block;
        }
        while (i < row.len) : (i += 1) row[i] = value;
    }
    pub fn pixel(self: *Surface, p: Point, value: u32) void {
        self.fill(.{ .x = p.x, .y = p.y, .w = 1, .h = 1 }, value);
    }
    pub fn fill(self: *Surface, rect: Rect, value: u32) void {
        const r = self.clip(rect) orelse return;
        for (r.y..r.y + r.h) |y| {
            const start = self.offset(r.x, @intCast(y));
            span(self.pixels[start..][0..r.w], color(value));
        }
        self.mark(r);
    }
    pub fn clear(self: *Surface, value: u32) void {
        self.fill(.{ .x = 0, .y = 0, .w = @intCast(self.width), .h = @intCast(self.height) }, value);
    }

    fn outcode(self: *const Surface, x: i64, y: i64) u4 {
        var result: u4 = 0;
        if (x < 0) result |= 1 else if (x >= self.width) result |= 2;
        if (y < 0) result |= 4 else if (y >= self.height) result |= 8;
        return result;
    }
    fn cross(a: i64, b: i64, divisor: i64) i64 {
        // Diferencias de i32 hasta 2^32-1: producto en i128 para no desbordar.
        return @intCast(@divTrunc(@as(i128, a) * b, divisor));
    }
    fn clipLine(self: *const Surface, a: Point, b: Point) ?Line {
        var l = Line{ .x0 = a.x, .y0 = a.y, .x1 = b.x, .y1 = b.y };
        const right: i64 = self.width - 1;
        const bottom: i64 = self.height - 1;
        for (0..8) |_| {
            const c0 = self.outcode(l.x0, l.y0);
            const c1 = self.outcode(l.x1, l.y1);
            if (c0 | c1 == 0) return l;
            if (c0 & c1 != 0) return null;
            const c = if (c0 != 0) c0 else c1;
            var x: i64 = undefined;
            var y: i64 = undefined;
            if (c & 8 != 0 or c & 4 != 0) {
                y = if (c & 8 != 0) bottom else 0;
                x = l.x0 + cross(l.x1 - l.x0, y - l.y0, l.y1 - l.y0);
            } else {
                x = if (c & 2 != 0) right else 0;
                y = l.y0 + cross(l.y1 - l.y0, x - l.x0, l.x1 - l.x0);
            }
            if (c0 != 0) {
                l.x0 = x;
                l.y0 = y;
            } else {
                l.x1 = x;
                l.y1 = y;
            }
        }
        return null; // límite defensivo de clipping, nunca iterar fuera de pantalla
    }
    pub fn line(self: *Surface, a: Point, b: Point, value: u32) void {
        const l = self.clipLine(a, b) orelse return;
        var x = l.x0;
        var y = l.y0;
        const dx: i64 = @intCast(@abs(l.x1 - x));
        const dy: i64 = -@as(i64, @intCast(@abs(l.y1 - y)));
        const sx: i64 = if (x < l.x1) 1 else -1;
        const sy: i64 = if (y < l.y1) 1 else -1;
        var err = dx + dy;
        while (true) {
            self.pixels[self.offset(@intCast(x), @intCast(y))] = color(value);
            if (x == l.x1 and y == l.y1) break;
            const twice = 2 * err;
            if (twice >= dy) {
                err += dy;
                x += sx;
            }
            if (twice <= dx) {
                err += dx;
                y += sy;
            }
        }
        self.mark(.{ .x = @intCast(@min(l.x0, l.x1)), .y = @intCast(@min(l.y0, l.y1)), .w = @intCast(dx + 1), .h = @intCast(-dy + 1) });
    }

    /// Copia dentro de la misma superficie: recorte simultáneo de origen y
    /// destino, orden de filas/columnas como memmove si hay solapamiento.
    pub fn copy(self: *Surface, src: Rect, dest: Point) void {
        if (src.w <= 0 or src.h <= 0) return;
        const left = @max(0, -@as(i64, src.x), -@as(i64, dest.x));
        const top = @max(0, -@as(i64, src.y), -@as(i64, dest.y));
        const right = @min(@as(i64, src.w), @as(i64, self.width) - src.x, @as(i64, self.width) - dest.x);
        const bottom = @min(@as(i64, src.h), @as(i64, self.height) - src.y, @as(i64, self.height) - dest.y);
        if (right <= left or bottom <= top) return;
        const sx: u32 = @intCast(@as(i64, src.x) + left);
        const sy: u32 = @intCast(@as(i64, src.y) + top);
        const dx: u32 = @intCast(@as(i64, dest.x) + left);
        const dy: u32 = @intCast(@as(i64, dest.y) + top);
        const w: u32 = @intCast(right - left);
        const h: u32 = @intCast(bottom - top);
        if (sx == dx and sy == dy) return;
        for (0..h) |i| {
            const row: u32 = @intCast(if (dy > sy) h - 1 - i else i);
            const source = self.pixels[self.offset(sx, sy + row)..][0..w];
            const target = self.pixels[self.offset(dx, dy + row)..][0..w];
            if (dy == sy and dx > sx) std.mem.copyBackwards(u32, target, source) else
                std.mem.copyForwards(u32, target, source);
        }
        self.mark(.{ .x = dx, .y = dy, .w = w, .h = h });
    }
};

test "geometría, stride, clipping y padding intacto" {
    const t = std.testing;
    var data = [_]u32{0xdeadbeef} ** 12;
    try t.expectError(error.InvalidGeometry, Surface.init(&data, 0, 3, 4));
    try t.expectError(error.InvalidGeometry, Surface.init(&data, 3, 3, 2));
    try t.expectError(error.InvalidGeometry, Surface.init(&data, 3, 3, std.math.maxInt(usize)));
    try t.expectError(error.ShortBuffer, Surface.init(data[0..11], 3, 3, 4));
    var s = try Surface.init(&data, 3, 3, 4);
    s.clear(0xff001122);
    s.clearDirty();
    s.fill(.{ .x = -2, .y = 1, .w = 4, .h = 8 }, 0xabcdef);
    s.fill(.{ .x = std.math.maxInt(i32), .y = 0, .w = std.math.maxInt(i32), .h = 2 }, 9);
    s.fill(.{ .x = 1, .y = 0, .w = -2, .h = 2 }, 9);
    try t.expectEqualSlices(u32, &.{0x1122,0x1122,0x1122,0xdeadbeef,0xabcdef,0xabcdef,0x1122,0xdeadbeef,0xabcdef,0xabcdef,0x1122,0xdeadbeef}, &data);
    try t.expectEqual(Region{ .x = 0, .y = 1, .w = 2, .h = 2 }, s.dirty.?);
    s.pixel(.{ .x = 2, .y = 0 }, 7);
    try t.expectEqual(Region{ .x = 0, .y = 0, .w = 3, .h = 3 }, s.dirty.?);
}
test "Bresenham, vertical extrema, fuera de pantalla y punto" {
    const t = std.testing;
    var data = [_]u32{0} ** 25;
    var s = try Surface.init(&data, 5, 5, 5);
    s.line(.{ .x = 4, .y = 4 }, .{ .x = 0, .y = 0 }, 1);
    for (0..5) |i| try t.expectEqual(@as(u32, 1), data[6 * i]);
    s.clearDirty();
    s.line(.{ .x = 2, .y = std.math.minInt(i32) }, .{ .x = 2, .y = std.math.maxInt(i32) }, 2);
    for (0..5) |i| try t.expectEqual(@as(u32, 2), data[i * 5 + 2]);
    try t.expectEqual(Region{ .x = 2, .y = 0, .w = 1, .h = 5 }, s.dirty.?);
    s.clearDirty();
    s.line(.{ .x = -10, .y = -9 }, .{ .x = -1, .y = 8 }, 3);
    try t.expect(s.dirty == null);
    s.line(.{ .x = 4, .y = 1 }, .{ .x = 4, .y = 1 }, 4);
    try t.expectEqual(@as(u32, 4), data[9]);
}
test "copias solapadas en dos ejes y recorte simultáneo" {
    const t = std.testing;
    var data = [_]u32{1,2,3,4,5,6,7,8,9,10,11,12};
    var s = try Surface.init(&data, 4, 3, 4);
    s.copy(.{ .x = 0, .y = 0, .w = 3, .h = 1 }, .{ .x = 1, .y = 0 });
    try t.expectEqualSlices(u32, &.{1,1,2,3}, data[0..4]);
    s.copy(.{ .x = 0, .y = 0, .w = 4, .h = 2 }, .{ .x = 0, .y = 1 });
    try t.expectEqualSlices(u32, &.{1,1,2,3,1,1,2,3,5,6,7,8}, &data);
    s.clearDirty();
    s.copy(.{ .x = -1, .y = 2, .w = 4, .h = 1 }, .{ .x = 0, .y = 0 });
    try t.expectEqualSlices(u32, &.{1,5,6,7}, data[0..4]);
    try t.expectEqual(Region{ .x = 1, .y = 0, .w = 3, .h = 1 }, s.dirty.?);
}
test "relleno por bloques: todas las alineaciones y anchos, vecinos intactos" {
    const t = std.testing;
    var data: [64]u32 align(16) = undefined;
    for (0..8) |x| {
        for (1..50) |w| {
            @memset(&data, 0xdeadbeef);
            var s = try Surface.init(&data, 64, 1, 64);
            s.fill(.{ .x = @intCast(x), .y = 0, .w = @intCast(w), .h = 1 }, 0xff123456);
            for (data, 0..) |p, i|
                try t.expectEqual(@as(u32, if (i >= x and i < x + w) 0x123456 else 0xdeadbeef), p);
        }
    }
}
