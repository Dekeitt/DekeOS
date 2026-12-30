//! dekeOS: un bucle, tres ventanas y ningún proceso.
const hw = @import("hw.zig");
const draw = @import("draw.zig");
const disk = @import("disk.zig");
const notes = @import("notes.zig");
const calc = @import("calc.zig");
const list = @import("list.zig");
const game = @import("game.zig");
const chip = @import("chip.zig");

const Input = extern struct { kind: u16, code: u16, value: i32 };
const keys_ahead = 32; // sucesos que esperan mientras se pinta o se guarda
const Events = struct {
    dev: usize,
    queue: hw.Queue(keys_ahead),
    buffer: [keys_ahead]Input,
    seen: u16,
};
var inputs: [2]Events = undefined;
var input_count: usize = undefined;
/// Sucesos recogidos y sin atender, sin los de fin de grupo.
var waiting: [32]packed struct(u32) { what: u16, value: i16 } = undefined;
var first: u16 = undefined;
var last: u16 = undefined;

pub const App = enum(u8) { notes, calc, list };
const sizes = [3]struct { w: i32, h: i32, title: []const u8 }{
    .{ .w = 164, .h = 208, .title = "Notas" },
    .{ .w = 125, .h = 104, .title = "Calculadora" },
    .{ .w = 125, .h = 98, .title = "Archivo" },
};
/// −(x + w) = ~x + (1 − w): la negación que pide Rect sale con un «no» y una suma.
const extents: [3]draw.Rect = .{ extent(0), extent(1), extent(2) };
fn extent(i: usize) draw.Rect {
    return .{ 0, 0, 1 - sizes[i].w, 1 - sizes[i].h };
}
const bar = 14;
const default_windows = [3]disk.Point{ .{ .x = 10, .y = 23 }, .{ .x = 187, .y = 23 }, .{ .x = 187, .y = 133 } };

var damaged: [6]draw.Rect = undefined;
var damaged_count: usize = undefined;
var mouse: [2]i32 = undefined;
var mouse_sent: [2]i32 = undefined;
var button: bool = undefined;
var drag: ?disk.Point = undefined;
var shift: bool = undefined;
var dirty_text: bool = undefined;
var dirty: bool = undefined;
var state: enum(u8) { saved, pending, failed } = undefined;

/// Zonas por repintar. Se juntan solo si se tocan: unir dos zonas lejanas obligaría a
/// pintar todo lo que hay entre ellas.
pub fn damage(r: draw.Rect) void {
    for (damaged[0..damaged_count]) |*d| if (draw.touches(d.*, r)) {
        d.* = @min(d.*, r);
        return;
    };
    if (damaged_count == damaged.len) {
        damaged[0] = @min(damaged[0], r);
        return;
    }
    damaged[damaged_count] = r;
    damaged_count += 1;
}
pub fn origin(app: App) struct { x: i32, y: i32 } {
    if (full()) return .{ .x = 0, .y = 0 };
    const p = (&disk.session.windows)[@intFromEnum(app)];
    return .{ .x = p.x, .y = p.y };
}
noinline fn frame(i: usize) draw.Rect {
    const p = (&disk.session.windows)[i];
    const at: draw.Rect = @bitCast([2]disk.Point{ p, p });
    return (at ^ draw.Rect{ 0, 0, -1, -1 }) +% (&extents)[i];
}
/// El editor ocupa toda la pantalla.
pub inline fn full() bool {
    return disk.session.full & 1 != 0;
}
fn toggle() void {
    focus(0);
    drag = null;
    disk.session.full ^= 1;
    touched();
    notes.arrange();
    draw.show(full());
    damaged_count = 0;
    everything();
}
pub fn everything() void {
    damage(comptime draw.rect(0, 0, draw.width, draw.height));
}
/// Lo que ocupa la pantalla: las ventanas (o el editor solo), el juego o un programa.
var mode: enum(u8) { desk, game, chip } = undefined;
/// Pone en marcha el juego o el programa de la nota abierta, o vuelve al escritorio. Se
/// guarda antes de salir de él: así nada de la sesión cambia mientras tanto y el único
/// temporizador queda libre. Su último aviso reintenta lo que no se pudiera guardar.
inline fn play(next: @TypeOf(mode)) void {
    drag = null;
    if (mode == .desk) {
        _ = save();
        // El programa usa la memoria de la nota: sin guardar se perdería.
        if (next == .chip and (dirty or !chip.load())) return;
        mode = next;
    } else {
        if (mode == .chip) _ = reload();
        mode = .desk;
    }
    draw.show(mode == .desk and full()); // sin anillo, cada orden va una sola vez
    damaged_count = 0;
    everything();
    if (mode == .game) {
        game.slide(mouse[0] - 24);
        game.enter();
    }
    if (mode != .desk) step();
}
fn step() void {
    hw.arm(1_041_667); // 60 pasos por segundo
    if (mode == .game) game.tick() else chip.tick();
}
/// Mueve la vista, y con ella lo que estuviera pendiente de repintar.
pub fn pan(distance: i32) void {
    draw.pan(distance);
    const d: i16 = @intCast(distance);
    for (damaged[0..damaged_count]) |*r| r.* += .{ 0, -d, 0, d };
}
/// Ha cambiado algo de la sesión: se guardará en cuanto haya medio segundo de calma.
pub fn touched() void {
    dirty = true;
    hw.arm(31_250_000);
    show(.pending);
}
pub fn changed() void {
    dirty_text = true;
    touched();
}
fn show(s: @TypeOf(state)) void {
    if (state == s) return;
    state = s;
    if (full()) {
        // No hay barra: para que se vea el error hay que volver a las ventanas.
        if (s == .failed and disk.present) toggle();
        return;
    }
    damage(draw.rect(242, 0, draw.width, bar));
}
fn save() bool {
    if (!dirty) return true;
    if (!disk.save(dirty_text)) {
        show(.failed);
        return false;
    }
    if (dirty_text) list.damageRow(disk.session.note);
    dirty = false;
    dirty_text = false;
    show(.saved);
    return true;
}
pub inline fn openNote(n: u8) void {
    if (n == disk.session.note) return;
    if (!save()) return; // no perder lo que hay sin guardar
    list.damageRow(disk.session.note);
    list.damageRow(n);
    disk.session.note = n;
    disk.session.cursor = 0;
    disk.session.top = 0;
    damage(frame(0));
    if (reload()) touched();
}
/// Lee del disco la nota abierta.
fn reload() bool {
    disk.load();
    const ok = disk.loaded();
    notes.reset();
    if (!ok) show(.failed);
    return ok;
}

fn title(f: draw.Rect) draw.Rect {
    return .{ f[0], f[1], f[2], -13 - f[1] };
}
/// Lo que `above` tapaba de `f` sale a la luz.
fn expose(f: draw.Rect, above: draw.Rect) void {
    if (draw.apart(f, above) < 0) damage(@max(f, above));
}
/// Trae una ventana al frente. Solo cambian los dos títulos y lo que estaba tapado.
fn focus(app: u8) void {
    const o = &disk.session.order;
    if (o[2] == app) return;
    const f = frame(app);
    const old = frame(o[2]);
    damage(title(old));
    damage(title(f));
    expose(f, old);
    if (o[0] == app) {
        expose(f, frame(o[1]));
        o[0] = o[1];
    }
    o[1] = o[2];
    o[2] = app;
    touched();
}

const plain: [58]u8 linksection(".rodata.gap") = "\x00\x001234567890-=\x00\x00qwertyuiop[]\n\x00asdfghjkl;'`\x00\\zxcvbnm,./\x00*\x00 ".*;
const shifted: [58]u8 linksection(".rodata.gap") = "\x00\x00!@#$%^&*()_+\x00\x00QWERTYUIOP{}\n\x00ASDFGHJKL:\"~\x00|ZXCVBNM<>?\x00*\x00 ".*;

fn key(code: u16, value: i32) void {
    switch (code) {
        0x110 => return press(value != 0),
        42, 54 => {
            shift = value != 0;
            return;
        },
        else => {},
    }
    if (mode != .desk) {
        if (code == 1 or code == 63 or code == 88) return if (value == 1) play(.desk);
        if (mode == .game) return game.key(code, value != 0);
        return chip.key(if (code < plain.len) plain[code] else 0, value != 0);
    }
    if (value == 0) return;
    const top = if (full()) 0 else (&disk.session.order)[2];
    switch (code) {
        63 => return play(.chip),
        87 => return toggle(),
        88 => return play(.game),
        15 => return if (full()) toggle() else focus((&disk.session.order)[0]),
        60 => {
            _ = save();
            return;
        },
        else => {},
    }
    const c = if (code < plain.len) (if (shift) &shifted else &plain)[code] else 0;
    switch (@as(App, @enumFromInt(top))) {
        .notes => if (c != 0) notes.insert(c) else notes.key(code),
        .calc => calc.press(if (c == 'c') 'C' else c),
        .list => list.key(code),
    }
}
fn press(down: bool) void {
    button = down;
    drag = null;
    if (!down) return;
    if (mode == .game) return game.launch();
    if (mode == .chip) return;
    if (full()) return notes.click(mouse[0], mouse[1]);
    var i: usize = 3;
    while (i > 0) {
        i -= 1;
        const app = (&disk.session.order)[i];
        const f = frame(app);
        if (!draw.covers(f, draw.rect(mouse[0], mouse[1], mouse[0] + 1, mouse[1] + 1))) continue;
        focus(app);
        const x = mouse[0] - f[0];
        const y = mouse[1] - f[1];
        if (y < 13) {
            drag = .{ .x = @intCast(x), .y = @intCast(y) };
        } else switch (@as(App, @enumFromInt(app))) {
            .notes => notes.click(x, y),
            .calc => calc.click(x, y),
            .list => list.click(y),
        }
        return;
    }
}
noinline fn place(i: usize, x: i32, y: i32) void {
    disk.session.windows[i] = .{
        .x = @intCast(@min(@max(x, 24 - sizes[i].w), draw.width - 24)),
        .y = @intCast(@min(@max(y, bar), draw.height - 12)),
    };
}
/// Fin de un grupo de eventos: aquí se juntan todos los movimientos pendientes.
fn settle() void {
    const Point = @Vector(2, i32);
    mouse = @min(@max(@as(Point, mouse), Point{ 0, 0 }), Point{ draw.width - 1, draw.height - 1 });
    if (@as(u64, @bitCast(mouse)) == @as(u64, @bitCast(mouse_sent))) return;
    mouse_sent = mouse;
    if (mode == .game) return game.slide(mouse[0] - 24);
    if (drag) |grab| {
        const i = (&disk.session.order)[2];
        damage(frame(i));
        place(i, mouse[0] - grab.x, mouse[1] - grab.y);
        damage(frame(i));
        touched();
    }
}
/// Recoge la entrada en el orden en que llega. Se llama también cada vez que se
/// despierta esperando al disco o a la GPU: así las colas no se llenan y una tecla no adelanta a
/// un clic anterior. Lo que no cabe se queda en su cola.
pub fn collect() void {
    for (inputs[0..input_count]) |*in| {
        while (in.seen != in.queue.done() and last -% first != waiting.len) {
            const e = (&in.buffer)[in.queue.take(in.seen, keys_ahead)];
            in.seen +%= 1;
            in.queue.publish(in.seen +% keys_ahead);
            if (e.kind == 0) continue;
            waiting[last % waiting.len] = .{ .what = e.kind << 12 | e.code, .value = @truncate(e.value) };
            last +%= 1;
        }
    }
}
fn poll() bool {
    collect();
    if (first == last) return false;
    while (true) {
        const e = waiting[first % waiting.len];
        first +%= 1;
        const i = e.what & 1;
        switch (e.what) {
            0x1000...0x1fff => {
                settle();
                key(e.what & 0xfff, e.value);
            },
            0x2000, 0x2001 => mouse[i] +%= e.value,
            0x3000, 0x3001 => mouse[i] = (@as(i32, e.value) * @as(i32, if (i == 0) draw.width else draw.height)) >> 15,
            else => {},
        }
        if (first == last) break;
    }
    settle();
    return true;
}

fn paint() void {
    draw.begin();
    for (damaged[0..damaged_count]) |r| region(r);
    damaged_count = 0;
    draw.kick();
}
fn region(r: draw.Rect) void {
    draw.clip = @max(r, draw.Rect{ 0, 0, -draw.width, -draw.height });
    if (-@as(i32, draw.clip[1]) - draw.clip[3] <= 0) return; // salió de la vista
    if (mode != .desk) {
        if (mode == .game) game.paint() else chip.paint();
        return draw.flush();
    }
    if (full()) {
        draw.fill(draw.clip, .panel);
        notes.paint(0, 0);
        return draw.flush();
    }
    // Lo que tapa del todo una ventana no se pinta.
    var from: usize = 3;
    while (from > 0) {
        from -= 1;
        if (draw.covers(frame((&disk.session.order)[from]), draw.clip)) break;
    } else {
        draw.fill(draw.rect(0, bar, draw.width, draw.height), .desk);
        draw.fill(draw.rect(0, 0, draw.width, bar), .panel);
        draw.text(8, 4, "dekeOS", 0x2fb39a, .panel);
        const label = switch (state) {
            .saved => "guardado",
            .pending => "...",
            .failed => if (disk.present) "ERROR" else "SIN DISCO",
        };
        draw.text(draw.width - 8 - @as(i32, @intCast(label.len * 6)), 4, label, 0x9fb0c6, .panel);
    }
    for (disk.session.order[from..]) |app| window(app);
    draw.flush();
}
noinline fn window(app: u8) void {
    const f = frame(app);
    if (!draw.touches(f, draw.clip)) return;
    const active = app == (&disk.session.order)[2];
    const color: draw.Solid = if (active) .accent else .dim;
    const x: i32 = f[0];
    const y: i32 = f[1];
    const inner = f +% draw.Rect{ 1, 13, 1, 1 };
    if (!draw.covers(inner, draw.clip)) {
        draw.fill(f, .dim); // el borde es lo que asoma
        if (active) draw.fill(title(f), .accent);
    }
    draw.fill(inner, .panel);
    draw.text(x + 5, y + 3, sizes[app].title, if (active) 0x10161f else 0xe8eef5, color);
    switch (@as(App, @enumFromInt(app))) {
        .notes => notes.paint(x, y),
        .calc => calc.paint(x, y),
        .list => list.paint(x, y),
    }
}

/// Una sesión con la suma correcta puede venir de otra versión: nada de ella se usa sin
/// limitar, porque un fallo aquí se repetiría en cada arranque.
fn restore() void {
    const s = disk.session;
    disk.restore();
    var seen: u32 = 0;
    for (s.order) |app| if (app < 3) {
        seen |= @as(u32, 1) << @intCast(app);
    };
    if (seen != 7) {
        s.windows = default_windows;
        s.order = .{ 2, 1, 0 };
    }
    s.note &= 7;
    for (0..3) |i| place(i, (&s.windows)[i].x, (&s.windows)[i].y);
}

export fn main() noreturn {
    hw.initInterrupts();
    var gpu: usize = 0;
    var i: usize = 0;
    while (hw.device(i)) |found| : (i += 1) switch (found[1]) {
        .block => disk.init(found[0]), // el disco ya lee mientras se prepara lo demás
        .gpu => gpu = found[0],
        .input => if (input_count < inputs.len) {
            const in = &inputs[input_count];
            input_count += 1;
            hw.open(found[0]);
            for (&in.queue.desc, &in.queue.avail.ring, 0..) |*d, *r, n| {
                d.* = .{ .addr = hw.physical(&in.buffer[n]), .len = 8, .flags = 2, .next = 0 };
                r.* = @intCast(n);
            }
            in.queue.setup(found[0], 0);
            in.queue.publish(keys_ahead);
            hw.run(found[0]);
        },
        else => {},
    };
    while (gpu == 0) hw.wait(); // sin pantalla no hay nada que hacer
    // Cada espera se tapa con trabajo de otro: la sesión llega mientras se prepara la
    // pantalla, y la nota mientras se dibuja el puntero.
    draw.init(gpu);
    restore();
    disk.load();
    draw.initPointer();
    const ok = disk.loaded();
    notes.arrange();
    draw.show(full());
    state = if (ok) .saved else .failed;
    mouse = .{ draw.width / 2, draw.height / 2 };
    everything();
    paint();
    hw.reg(0x400000).* = 'D';
    while (true) {
        const news = poll();
        draw.movePointer(mouse);
        if (news) {
            paint();
        } else if (hw.timer_fired) {
            hw.timer_fired = false;
            if (mode != .desk) step() else _ = save();
            paint();
        } else hw.wait();
    }
}

pub const panic = @import("std").debug.FullPanic(struct {
    fn call(_: []const u8, _: ?usize) noreturn {
        @trap(); // excepción → arranque limpio desde ROM
    }
}.call);
