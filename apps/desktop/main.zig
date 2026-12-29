//! Compositor original EL0. Un fondo, dos ventanas y cursor, sin acceso DMA.
const model = @import("model.zig");
extern fn nano_call(u64, u64, u64, u64) i64;
const Rect = model.Rect;
const Command = extern struct { x: u16, y: u16, w: u16, h: u16, color: u32, reserved: u32 = 0 };
const max_batch = 16;
var marker: u64 = 0x4e414e4f;
const title: []const u8 = "NanoOS desktop EL0\n";
comptime {
    if (@sizeOf(Command) != 16) @compileError("desktop ABI");
}
fn exit(status: u64) noreturn {
    _ = nano_call(2, status, 0, 0);
    unreachable;
}
const Painter = struct {
    dirty: Rect,
    batch: [max_batch]Command = undefined,
    count: usize = 0,
    pixels: u32 = 0,
    fn flush(p: *Painter) void {
        if (p.count == 0) return;
        if (nano_call(10, @intFromPtr(&p.batch), p.count, 0) != @as(i64, @intCast(p.count))) exit(2);
        p.count = 0;
        p.pixels = 0;
    }
    fn fill(p: *Painter, rect: Rect, color: u32) void {
        const r = rect.intersect(p.dirty) orelse return;
        const area: u32 = @intCast(r.w * r.h);
        if (p.count == max_batch or p.pixels + area > model.width * model.height * 2) p.flush();
        p.batch[p.count] = .{ .x = @intCast(r.x), .y = @intCast(r.y), .w = @intCast(r.w), .h = @intCast(r.h), .color = color };
        p.count += 1;
        p.pixels += area;
    }
    fn box(p: *Painter, x: i32, y: i32, w: i32, h: i32, color: u32) void {
        p.fill(.{ .x = x, .y = y, .w = w, .h = h }, color);
    }
    fn window(p: *Painter, state: *const model.State, id: usize) void {
        const win = state.windows[id];
        if (!win.visible) return;
        const r = win.rect;
        const accent: u32 = if (id == 0) 0x41c7b1 else 0x91a7ff;
        p.fill(r, 0x445568);
        p.box(r.x + 1, r.y + 1, r.w - 2, r.h - 2, 0x152334);
        p.box(r.x + 1, r.y + 1, r.w - 2, 19, if (state.focus == id) accent else 0x33465a);
        p.box(r.x + 8, r.y + 6, 8, 8, 0x102032);
        p.box(r.x + 21, r.y + 8, if (id == 0) 35 else 26, 4, 0x102032);
        p.box(r.x + r.w - 14, r.y + 5, 9, 10, 0x102032);
        p.box(r.x + r.w - 12, r.y + 9, 5, 2, 0xf3f6fa);
        p.box(r.x + 12, r.y + 32, r.w - 24, 2, 0x33465a);
        if (id == 0) {
            for (0..5) |i| {
                const h: i32 = if (win.pulse) 14 + @as(i32, @intCast(i)) * 8 else 46 - @as(i32, @intCast(i)) * 7;
                p.box(r.x + 18 + @as(i32, @intCast(i)) * 27, r.y + 100 - h, 17, h, accent);
            }
        } else {
            p.box(r.x + 12, r.y + 46, 36, 36, if (win.pulse) 0x41c7b1 else 0xbe8d58);
            p.box(r.x + 58, r.y + 48, 82, 5, 0x9caec2);
            p.box(r.x + 58, r.y + 62, 57, 4, 0x445568);
            p.box(r.x + 58, r.y + 75, 70, 4, 0x445568);
        }
    }
};
fn render(s: *model.State) void {
    const dirty = s.dirty orelse return;
    var p = Painter{ .dirty = dirty };
    p.fill(model.screen, 0x0b1725);
    p.box(0, 0, 320, 24, 0x203248);
    p.box(8, 7, 10, 10, 0x41c7b1);
    p.box(24, 9, 36, 5, 0xb5c4d2);
    p.box(284, 9, 28, 5, 0x91a7ff);
    if (s.focus) |f| {
        p.window(s, 1 - f);
        p.window(s, f);
    } else {
        p.window(s, 0);
        p.window(s, 1);
    }
    p.box(s.x, s.y, 2, 10, 0xf3f6fa);
    p.box(s.x + 2, s.y + 2, 2, 6, 0xf3f6fa);
    p.box(s.x + 4, s.y + 4, 4, 2, 0xf3f6fa);
    p.flush();
    if (nano_call(11, 0, 0, 0) <= 0) exit(3);
    s.dirty = null;
}
export fn _start() callconv(.c) noreturn {
    if (@as(*volatile u64, &marker).* != 0x4e414e4f) exit(1);
    _ = nano_call(1, 1, @intFromPtr(title.ptr), title.len);
    // Pruebas reales de la frontera antes del primer frame.
    var cmd = Command{ .x = 319, .y = 0, .w = 2, .h = 1, .color = 0xffffff };
    if (nano_call(10, @intFromPtr(&cmd), 1, 0) != -22 or
        nano_call(10, 0x0a000000, 1, 0) != -14 or
        nano_call(10, @intFromPtr(&cmd), 17, 0) != -22 or
        nano_call(11, 0, 0, 0) != 0) exit(4);
    // Textos: sin hueco para sus caracteres, con uno no imprimible y fuera del glifo.
    var text = [2]Command{ .{ .x = 0, .y = 0, .w = 1, .h = 1, .color = 0, .reserved = 0x0101 }, @bitCast([_]u8{'A'} ++ [_]u8{0} ** 15) };
    if (nano_call(10, @intFromPtr(&text), 1, 0) != -22) exit(4);
    text[0].reserved = 0x060101;
    if (nano_call(10, @intFromPtr(&text), 2, 0) != -22) exit(4);
    text[0].reserved = 0x0101;
    text[1].x = 7;
    if (nano_call(10, @intFromPtr(&text), 2, 0) != -22) exit(4);
    var state = model.State{};
    render(&state);
    while (true) {
        const value = nano_call(12, 0, 0, 0);
        if (value < 0) exit(5);
        const bits: u64 = @bitCast(value);
        if (state.event(@truncate(bits >> 48), @truncate(bits >> 32), @bitCast(@as(u32, @truncate(bits))))) exit(0);
        render(&state);
    }
}
