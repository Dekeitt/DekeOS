//! Dibujo sobre VirtIO GPU sin tener la pantalla en RAM.
//!
//! El recurso de la GPU se respalda con una lista de tramos que no describe una imagen,
//! sino una paleta: una banda de trabajo de 7 filas para texto y, por cada color, muchas
//! filas que apuntan a la MISMA línea de memoria. Rellenar un rectángulo es pedir a la GPU
//! que copie de ahí: cuesta lo mismo para 10 píxeles que para 10.000, y la CPU no escribe
//! ninguno.
const hw = @import("hw.zig");
const font = @import("font.zig");

pub const width = 320;
pub const height = 240;
const stride = width * 4;
const band_rows = 7;
const band_bytes = stride * band_rows;
const solid_rows = 32; // filas que cubre un relleno con una sola orden
const slots = 16;

pub const Solid = enum { desk, panel, accent, dim, ink };
const palette = [_]u32{ 0x10161f, 0x1d2735, 0x2fb39a, 0x34435a, 0xe8eef5 };
const Entry = extern struct { addr: u64, len: u32, pad: u32 = 0 };

/// Todas las órdenes que se usan caben aquí: cuatro enteros y dos campos de 64 bits.
const Command = extern struct {
    kind: u32,
    flags: u32,
    fence: u64,
    context: u64,
    a: u32,
    b: u32,
    c: u32,
    d: u32,
    e: u64,
    f: u64,
};
comptime {
    if (@sizeOf(Command) != 56) @compileError("formato de orden");
}

var dev: usize = undefined;
var queue: hw.Queue(slots * 2) = undefined;
var commands: [slots]Command = undefined;
var answer: [3]u64 = undefined;
var next: u16 = undefined;
var band_x: u32 = undefined;
var pointer: hw.Queue(2) = undefined;
var pointer_command: Command = undefined;

const Pixels = extern struct {
    band: [band_rows][width]u32,
    solid: [palette.len][width]u32,
};
var pixels: Pixels align(16) linksection(".pixels") = undefined;

pub const Rect = struct {
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
    pub fn join(a: *Rect, b: Rect) void {
        a.x0 = @min(a.x0, b.x0);
        a.y0 = @min(a.y0, b.y0);
        a.x1 = @max(a.x1, b.x1);
        a.y1 = @max(a.y1, b.y1);
    }
    pub fn touches(a: Rect, b: Rect) bool {
        return a.x0 <= b.x1 and b.x0 <= a.x1 and a.y0 <= b.y1 and b.y0 <= a.y1;
    }
    pub fn covers(a: Rect, b: Rect) bool {
        return a.x0 <= b.x0 and a.y0 <= b.y0 and a.x1 >= b.x1 and a.y1 >= b.y1;
    }
};
pub var clip: Rect = undefined;

pub fn kick() void {
    if (queue.avail.idx == next) return;
    queue.publish(next);
    queue.kick(dev, 0);
}
/// Espera a que la GPU haya leído todo lo pedido.
pub fn sync() void {
    kick();
    while (queue.done() != next) hw.wait();
}
fn send(kind: u32, a: u32, b: u32, c: u32, d: u32, e: u64, f: u64) void {
    if (next -% queue.done() == slots) sync();
    const o = &commands[next % slots];
    o.kind = kind;
    o.a = a;
    o.b = b;
    o.c = c;
    o.d = d;
    o.e = e;
    o.f = f;
    next +%= 1;
}

/// `scratch` es memoria libre para las listas, que la GPU lee una sola vez.
pub fn init(base: usize, scratch: *align(16) [4096]u8) void {
    dev = base;
    hw.open(base);
    for (&queue.desc, 0..) |*d, i| d.* = if (i % 2 == 0)
        .{ .addr = hw.physical(&commands[i / 2]), .len = 56, .flags = 1, .next = @intCast(i + 1) }
    else
        .{ .addr = hw.physical(&answer), .len = 24, .flags = 2, .next = 0 };
    for (&queue.avail.ring, 0..) |*r, i| r.* = @intCast(i * 2 % (slots * 2));
    for (&pointer.desc) |*d| d.* = .{ .addr = hw.physical(&pointer_command), .len = 56, .flags = 0, .next = 0 };
    pointer.avail.flags = 1;
    pointer.avail.ring[1] = 1;
    queue.setup(base, 0);
    pointer.setup(base, 1);
    hw.run(base);

    for (&pixels.solid, palette) |*line, color| {
        const wide: *[width / 8]@Vector(8, u32) = @ptrCast(@alignCast(line));
        for (wide) |*w| w.* = @splat(color);
    }
    const entries: [*]Entry = @ptrCast(@alignCast(scratch[32..]));
    entries[0] = .{ .addr = hw.physical(&pixels.band), .len = band_bytes };
    var n: usize = 1;
    for (&pixels.solid) |*line| for (0..solid_rows) |_| {
        entries[n] = .{ .addr = hw.physical(line), .len = stride };
        n += 1;
    };
    send(0x101, 1, 2, width, height, 0, 0);
    attach(scratch, 1, n);
    send(0x103, 0, 0, width, height, 1 << 32, 0);
    kick();
}

/// La lista va a continuación de la orden, en el mismo tramo de memoria.
fn attach(scratch: *align(16) [4096]u8, resource: u32, n: usize) void {
    const o: *Command = @ptrCast(scratch);
    o.kind = 0x106;
    o.flags = 0;
    o.fence = 0;
    o.context = 0;
    o.a = resource;
    o.b = @intCast(n);
    const d = &queue.desc[next % slots * 2];
    d.addr = hw.physical(scratch);
    d.len = @intCast(32 + n * @sizeOf(Entry));
    next +%= 1;
}
/// Devuelve a su sitio los descriptores que usó attach(). Requiere sync().
pub fn finish() void {
    for (0..slots) |i| {
        queue.desc[i * 2].addr = hw.physical(&commands[i]);
        queue.desc[i * 2].len = 56;
    }
}

/// Puntero por hardware: 64×64 píxeles que solo existen en la GPU.
pub fn initPointer(scratch: *align(16) [4096]u8) void {
    // Solo la flecha ocupa memoria: el resto de sus filas son la misma línea a cero.
    const blank: *[64]V = @ptrCast(@alignCast(&pixels.band));
    for (blank) |*v| v.* = zero;
    const art: *[12][16]u32 = @ptrCast(blank[16..]);
    const entries: [*]Entry = @ptrCast(@alignCast(scratch[32..]));
    for (0..11) |y| {
        for (0..y + 1) |x| art[y][x] = if (x == 0 or x == y or y == 10) 0xff000000 else 0xffffffff;
        entries[y * 2] = .{ .addr = hw.physical(&art[y]), .len = 64 };
        entries[y * 2 + 1] = .{ .addr = hw.physical(blank), .len = 192 };
    }
    for (22..75) |y| entries[y] = .{ .addr = hw.physical(blank), .len = 256 };
    send(0x101, 2, 1, 64, 64, 0, 0);
    attach(scratch, 2, 75);
    send(0x105, 0, 0, 64, 64, 0, 2);
    sync();
}
pub fn movePointer(x: i32, y: i32) void {
    pointer_command.a = 0;
    pointer_command.b = @intCast(x);
    pointer_command.c = @intCast(y);
    // Con dos avisos sin leer, la GPU ya va a encontrar la posición nueva.
    const idx = pointer.avail.idx;
    if (idx -% pointer.done() == 2) return;
    // Mover solo vale cuando la GPU ya ha leído la orden que le dio forma.
    pointer_command.kind = if (pointer.done() == 0) 0x300 else 0x301;
    pointer_command.e = 2;
    pointer.publish(idx +% 1);
    pointer.kick(dev, 1);
}

pub fn fill(x0: i32, y0: i32, x1: i32, y1: i32, color: Solid) void {
    const l = @max(x0, clip.x0);
    const r = @min(x1, clip.x1);
    var y = @max(y0, clip.y0);
    const bottom = @min(y1, clip.y1);
    if (l >= r) return;
    while (y < bottom) : (y += solid_rows) {
        const offset = band_bytes + @as(u64, @intFromEnum(color)) * solid_rows * stride;
        send(0x105, @bitCast(l), @bitCast(y), @bitCast(r - l), @bitCast(@min(bottom - y, solid_rows)), offset, 1);
    }
}

/// ¿Toca el recorte una línea de texto en `y`?
pub inline fn visible(y: i32) bool {
    return y < clip.y1 and y + band_rows > clip.y0;
}
/// Dibuja solo las letras que caen en el recorte, de dos en dos: 12 píxeles son tres
/// registros vectoriales justos. Las envía con una orden.
pub fn text(x: i32, y: i32, s: []const u8, ink: u32, paper: Solid) void {
    if (!visible(y)) return;
    const from: usize = @intCast(@divTrunc(@max(clip.x0 - x, 0), 6));
    const to = @min(s.len, @as(usize, @intCast(@divTrunc(@max(clip.x1 - x + 5, 0), 6))));
    if (from >= to) return;
    const size: u32 = @intCast((to - from) * 6);
    if (band_x + size > usable) {
        sync();
        band_x = 0;
    }
    const f: V = @splat(ink);
    const b: V = @splat(palette[@intFromEnum(paper)]);
    var out: [*]u32 = pixels.band[0][band_x..].ptr;
    var i = from;
    while (i < to) : (i += 2) {
        // Con un número impar, la segunda es lo que haya detrás: queda fuera del envío.
        const g = glyph(s.ptr[i]);
        const h = glyph(s.ptr[i + 1]);
        const pair: @Vector(16, u8) = @bitCast([2]u64{ g | h << 48, h >> 16 });
        const wide: [4]V = @bitCast(@as(@Vector(16, u32), pair));
        const c0 = wide[0];
        const c1 = wide[1];
        const c2 = wide[2];
        var bit: V = @splat(1);
        var line = out;
        for (0..band_rows) |_| {
            line[0..4].* = @select(u32, c0 & bit != zero, f, b);
            line[4..8].* = @select(u32, c1 & bit != zero, f, b);
            line[8..12].* = @select(u32, c2 & bit != zero, f, b);
            bit += bit;
            line += width;
        }
        out += 12;
    }
    // Recortar es enviar menos: la GPU admite cualquier rectángulo de la banda.
    const start = x + @as(i32, @intCast(from * 6));
    const l = @max(start, clip.x0);
    const r = @min(start + @as(i32, @bitCast(size)), clip.x1);
    const top = @max(y, clip.y0);
    const bottom = @min(y + band_rows, clip.y1);
    const offset = (band_x + @as(u32, @intCast(l - start)) + @as(u32, @intCast(top - y)) * width) * 4;
    band_x += size;
    send(0x105, @bitCast(l), @bitCast(top), @bitCast(r - l), @bitCast(bottom - top), offset, 1);
}
const V = @Vector(4, u32);
const zero: V = @splat(0);
const usable = width / 12 * 12 - 12; // la pareja que sobra no debe pisar la fila siguiente
/// Seis columnas de un byte; la sexta es la separación.
inline fn glyph(c: u8) u64 {
    const code = c -% font.first;
    const g = &font.table[if (code < font.table.len) code else '?' - font.first];
    return @as(*align(1) const u32, @ptrCast(g)).* | @as(u64, g[4]) << 32;
}

pub fn begin() void {
    if (queue.done() == next) band_x = 0;
}
/// Enseña el recorte. No espera: la CPU sigue mientras la GPU trabaja.
pub fn flush() void {
    send(0x104, @bitCast(clip.x0), @bitCast(clip.y0), @bitCast(clip.x1 - clip.x0), @bitCast(clip.y1 - clip.y0), 1, 0);
}
