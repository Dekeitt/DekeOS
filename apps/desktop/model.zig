//! Modelo puro: dos ventanas, foco, z-order, cursor y rectángulo sucio.
const std = @import("std");
pub const width = 320;
pub const height = 240;
pub const Rect = struct {
    x: i32, y: i32, w: i32, h: i32,
    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h;
    }
    pub fn intersect(a: Rect, b: Rect) ?Rect {
        const x = @max(a.x, b.x);
        const y = @max(a.y, b.y);
        const w = @min(a.x + a.w, b.x + b.w) - x;
        const h = @min(a.y + a.h, b.y + b.h) - y;
        return if (w > 0 and h > 0) .{ .x = x, .y = y, .w = w, .h = h } else null;
    }
    pub fn unite(a: Rect, b: Rect) Rect {
        const x = @min(a.x, b.x);
        const y = @min(a.y, b.y);
        return .{ .x = x, .y = y, .w = @max(a.x + a.w, b.x + b.w) - x, .h = @max(a.y + a.h, b.y + b.h) - y };
    }
};
pub const screen = Rect{ .x = 0, .y = 0, .w = width, .h = height };
pub const Window = struct { rect: Rect, visible: bool = true, pulse: bool = false };
pub const State = struct {
    windows: [2]Window = .{
        .{ .rect = .{ .x = 18, .y = 49, .w = 168, .h = 116 } },
        .{ .rect = .{ .x = 127, .y = 94, .w = 170, .h = 116 } },
    },
    focus: ?usize = 1,
    x: i32 = 8,
    y: i32 = 32,
    dx: i64 = 0,
    dy: i64 = 0,
    drag: ?usize = null,
    dirty: ?Rect = screen,
    pub fn mark(s: *State, rect: Rect) void {
        const r = rect.intersect(screen) orelse return;
        s.dirty = if (s.dirty) |old| old.unite(r) else r;
    }
    fn cursor(s: *const State) Rect {
        return .{ .x = s.x, .y = s.y, .w = 8, .h = 10 };
    }
    fn raise(s: *State, id: usize) void {
        if (s.focus == id) return;
        if (s.focus) |old| s.mark(s.windows[old].rect);
        s.focus = id;
        s.mark(s.windows[id].rect);
    }
    fn close(s: *State, id: usize) void {
        s.mark(s.windows[id].rect);
        s.windows[id].visible = false;
        s.drag = null;
        const other = 1 - id;
        s.focus = if (s.windows[other].visible) other else null;
        if (s.focus) |f| s.mark(s.windows[f].rect);
    }
    fn hit(s: *const State) ?usize {
        if (s.focus) |f| {
            if (s.windows[f].visible and s.windows[f].rect.contains(s.x, s.y)) return f;
        }
        for (0..2) |id| if (s.windows[id].visible and s.windows[id].rect.contains(s.x, s.y)) return id;
        return null;
    }
    pub fn event(s: *State, kind: u16, code: u16, value: i32) bool {
        switch (kind) {
            2 => {
                if (code == 0) s.dx = std.math.clamp(s.dx + value, -4096, 4096);
                if (code == 1) s.dy = std.math.clamp(s.dy + value, -4096, 4096);
            },
            0 => if (code == 0 and (s.dx != 0 or s.dy != 0)) {
                const x: i32 = @intCast(std.math.clamp(@as(i64, s.x) + s.dx, 0, width - 1));
                const y: i32 = @intCast(std.math.clamp(@as(i64, s.y) + s.dy, 0, height - 1));
                s.dx = 0;
                s.dy = 0;
                if (x != s.x or y != s.y) {
                    s.mark(s.cursor());
                    if (s.drag) |id| {
                        const r = &s.windows[id].rect;
                        s.mark(r.*);
                        r.x = std.math.clamp(r.x + x - s.x, 0, width - r.w);
                        r.y = std.math.clamp(r.y + y - s.y, 26, height - r.h);
                        s.mark(r.*);
                    }
                    s.x = x;
                    s.y = y;
                    s.mark(s.cursor());
                }
            },
            1 => {
                if (code == 272) {
                    if (value == 0) s.drag = null else if (value == 1) {
                        if (s.hit()) |id| {
                            s.raise(id);
                            const r = s.windows[id].rect;
                            if (s.y < r.y + 20) {
                                if (s.x >= r.x + r.w - 18) s.close(id) else s.drag = id;
                            }
                        }
                    }
                } else if (value == 1) switch (code) {
                    1 => return true,
                    15 => if (s.focus) |id| {
                        if (s.windows[1 - id].visible) s.raise(1 - id);
                    },
                    28 => if (s.focus) |id| {
                        s.windows[id].pulse = !s.windows[id].pulse;
                        s.mark(s.windows[id].rect);
                    },
                    16 => if (s.focus) |id| s.close(id),
                    19 => {
                        for (0..2) |id| {
                            s.windows[id].visible = true;
                            s.mark(s.windows[id].rect);
                        }
                        s.raise(1);
                    },
                    else => {},
                };
            },
            else => {},
        }
        return false;
    }
};
test "foco, arrastre y cierre" {
    const t = std.testing;
    var s = State{};
    s.dirty = null;
    _ = s.event(2, 0, 30);
    _ = s.event(2, 1, 26);
    try t.expect(s.dirty == null);
    _ = s.event(0, 0, 0);
    _ = s.event(1, 272, 1);
    try t.expectEqual(@as(?usize, 0), s.focus);
    try t.expectEqual(@as(?usize, 0), s.drag);
    _ = s.event(2, 0, 24);
    _ = s.event(2, 1, 12);
    _ = s.event(0, 0, 0);
    try t.expectEqual(@as(i32, 42), s.windows[0].rect.x);
    try t.expectEqual(@as(i32, 61), s.windows[0].rect.y);
    _ = s.event(1, 272, 0);
    _ = s.event(1, 15, 1);
    try t.expectEqual(@as(?usize, 1), s.focus);
    _ = s.event(1, 28, 1);
    try t.expect(s.windows[1].pulse);
    s.x = 286;
    s.y = 103;
    _ = s.event(1, 272, 1);
    try t.expect(!s.windows[1].visible);
    try t.expectEqual(@as(?usize, 0), s.focus);
}
test "límites y recuperación" {
    const t = std.testing;
    var s = State{};
    _ = s.event(2, 0, std.math.maxInt(i32));
    _ = s.event(2, 1, std.math.minInt(i32));
    _ = s.event(0, 0, 0);
    try t.expectEqual(@as(i32, 319), s.x);
    try t.expectEqual(@as(i32, 0), s.y);
    _ = s.event(1, 16, 1);
    _ = s.event(1, 16, 1);
    try t.expect(s.focus == null);
    _ = s.event(1, 19, 1);
    try t.expect(s.windows[0].visible and s.windows[1].visible);
    try t.expect(s.event(1, 1, 1));
}
