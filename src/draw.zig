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
/// La imagen de la GPU es más ancha que la pantalla: en la banda caben así tres filas del
/// editor (156 píxeles) en vez de dos, y hay que esperar a la GPU un tercio menos.
const pitch = 468;
const stride = pitch * 4;
/// Un relleno repite este trozo a lo ancho.
const tile = 64;
const tiles = width / tile;
const band_rows = 7;
const band_bytes = stride * band_rows;
const solid_rows = 32; // filas que cubre un relleno con una sola orden
const slots = 16;

/// El anfitrión recorre la lista desde el principio en cada relleno: van por orden de uso.
pub const Solid = enum { panel, dim, desk, accent };
const palette = [_]u32{ 0x1d2735, 0x34435a, 0x10161f, 0x2fb39a };
const Entry = extern struct { addr: u64, len: u32, pad: u32 = 0 };
/// Lo mismo en un registro: dirección y longitud.
const Whole = @Vector(2, u64);

/// Todas las órdenes que se usan caben aquí: cuatro enteros y dos campos de 64 bits.
const Command = extern struct {
    kind: u32,
    flags: u32,
    fence: u64,
    context: u64,
    a: i32,
    b: i32,
    c: i32,
    d: i32,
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
var pointer: hw.Queue(1) = undefined;
var pointer_command: Command = undefined;

const Pixels = extern struct {
    // Delante de la banda: el último trozo de cada fila se pasa del color, por la parte que
    // cae fuera de la pantalla, y tiene que seguir siendo memoria.
    solid: [palette.len][tile]u32,
    band: [band_rows][pitch]u32,
};
var pixels: Pixels align(16) linksection(".pixels") = undefined;

/// Rectángulo en un registro: x0, y0, −x1, −y1. Con las dos últimas negadas, unir es un
/// mínimo por componentes, recortar un máximo y contener una sola comparación.
pub const Rect = @Vector(4, i16);
pub noinline fn rect(x0: i32, y0: i32, x1: i32, y1: i32) Rect {
    return .{ @truncate(x0), @truncate(y0), @truncate(-x1), @truncate(-y1) };
}
pub inline fn covers(a: Rect, b: Rect) bool {
    return @reduce(.And, a <= b);
}
/// Negativo si comparten algún píxel, cero si solo se tocan por un lado.
pub inline fn apart(a: Rect, b: Rect) i16 {
    return @reduce(.Max, a +% @shuffle(i16, b, undefined, [4]i32{ 2, 3, 0, 1 }));
}
pub inline fn touches(a: Rect, b: Rect) bool {
    return apart(a, b) <= 0;
}
pub var clip: Rect = undefined;

pub fn kick() void {
    if (queue.avail.idx == next) return;
    queue.publish(next);
    queue.kick(dev, 0);
}
/// Espera a que la GPU haya leído todo lo pedido.
pub fn sync() void {
    kick();
    while (queue.done() != next) hw.waitBusy();
}
/// Descriptor para la orden siguiente. Si no queda ninguno, espera.
noinline fn reserve() u16 {
    if (next -% queue.done() == slots) sync();
    const id = queue.take(next, slots);
    next +%= 1;
    return id;
}
fn send(kind: u32, a: i32, b: i32, c: i32, d: i32, e: u64, f: u64) void {
    const o = &commands[reserve() / 2];
    o.kind = kind;
    o.a = a;
    o.b = b;
    o.c = c;
    o.d = d;
    o.e = e;
    o.f = f;
}

/// Las listas de memoria, que la GPU lee una sola vez, pasan por la banda, menos su
/// primera fila: hasta el primer texto no la usa nadie.
const Scratch = extern struct { command: [32]u8, entries: [palette.len * solid_rows * tiles + 1]Entry };
const scratch: *align(16) Scratch = @ptrCast(@alignCast(&pixels.band[1]));
comptime {
    if (@sizeOf(Scratch) > band_bytes - stride) @compileError("la lista no cabe en la banda");
}

/// Cada orden tiene dos descriptores fijos: ella misma y la respuesta, que nadie mira.
noinline fn describe() void {
    for (0..slots) |i| queue.desc[i * 2 ..][0..2].* = .{
        .{ .addr = hw.physical(&commands[i]), .len = 56, .flags = 1, .next = @intCast(i * 2 + 1) },
        .{ .addr = hw.physical(&answer), .len = 24, .flags = 2, .next = 0 },
    };
}

pub fn init(base: usize) void {
    dev = base;
    hw.open(base);
    describe();
    for (queue.used.ring[slots..], 0..) |*r, i| r.id = @intCast(i * 2);
    pointer.desc[0] = .{ .addr = hw.physical(&pointer_command), .len = 56, .flags = 0, .next = 0 };
    queue.setup(base, 0);
    pointer.setup(base, 1);
    hw.run(base);

    for (&pixels.solid, palette) |*line, color| {
        const wide: *[tile / 8]@Vector(8, u32) = @ptrCast(@alignCast(line));
        for (wide) |*w| w.* = @splat(color);
    }
    scratch.entries[0] = .{ .addr = hw.physical(&pixels.band), .len = band_bytes };
    var row: [*][tiles]Whole = @ptrCast(@alignCast(&scratch.entries[1]));
    for (&pixels.solid) |*line| {
        const part: Whole = .{ hw.physical(line), tile * 4 };
        for (0..solid_rows) |_| {
            row[0] = .{ part, part, part, part, .{ part[0], stride - (tiles - 1) * tile * 4 } };
            row += 1;
        }
    }
    send(0x101, 1, 2, pitch, height * 2, 0, 0);
    attach(1, scratch.entries.len);
    send(0x103, 0, 0, width, height, 1 << 32, 0);
    kick();
}

/// La lista va a continuación de la orden, en el mismo tramo de memoria.
fn attach(resource: i32, n: usize) void {
    const o: *Command = @ptrCast(scratch);
    o.kind = 0x106;
    o.flags = 0;
    o.fence = 0;
    o.context = 0;
    o.a = resource;
    o.b = @intCast(n);
    const d = &queue.desc[reserve()];
    d.addr = hw.physical(scratch);
    d.len = @intCast(32 + n * @sizeOf(Entry));
}
/// Puntero por hardware: 64×64 píxeles que solo existen en la GPU.
pub fn initPointer() void {
    sync(); // la lista anterior ya está leída
    // Solo la flecha ocupa memoria: el resto de sus filas son la misma línea a cero.
    const blank: *[64]V = @ptrCast(@alignCast(&pixels.band));
    for (blank) |*v| v.* = zero;
    const art: *[12][16]u32 = @ptrCast(blank[16..]);
    const entries: [*]Entry = &scratch.entries;
    for (0..11) |y| {
        for (0..y + 1) |x| art[y][x] = if (x == 0 or x == y or y == 10) 0xff000000 else 0xffffffff;
        entries[y * 2] = .{ .addr = hw.physical(&art[y]), .len = 64 };
        entries[y * 2 + 1] = .{ .addr = hw.physical(blank), .len = 192 };
    }
    for (22..75) |y| entries[y] = .{ .addr = hw.physical(blank), .len = 256 };
    send(0x101, 2, 1, 64, 64, 0, 0);
    attach(2, 75);
    send(0x105, 0, 0, 64, 64, 0, 2);
    sync();
    describe(); // devuelve a su sitio los que usó attach()
}
/// Lleva el puntero a `at`. Hay una orden como mucho y no se toca hasta que la GPU la
/// devuelve. Si aún no lo ha hecho se le pide que avise: el bucle principal volverá a
/// pasar por aquí y saldrá la última posición, aunque el ratón ya no se mueva.
pub fn movePointer(at: [2]i32) void {
    const o = &pointer_command;
    if (@as(u64, @bitCast(at)) == @as(u64, @bitCast([2]i32{ o.b, o.c }))) return;
    const quiet = @as(*volatile u16, &pointer.avail.flags);
    if (pointer.done() != pointer.avail.idx) {
        quiet.* = 0;
        hw.barrier();
        if (pointer.done() != pointer.avail.idx) return; // si no, ha terminado sin avisar
    }
    quiet.* = 1;
    o.kind = if (o.kind == 0) 0x300 else 0x301; // la primera le da forma
    o.b = at[0];
    o.c = at[1];
    o.e = 2;
    pointer.publish(pointer.avail.idx +% 1);
    pointer.kick(dev, 1);
}

/// A pantalla completa la imagen es un anillo: el doble de alta y con todo dibujado dos
/// veces, a una pantalla de distancia. Así cualquier trozo de 240 filas es una vista
/// continua, y desplazar es enseñar otro trozo.
pub var ring: bool = undefined;
var shown: i32 = undefined; // primera fila que se ve
var moved: bool = undefined;
pub inline fn show(full: bool) void {
    ring = full;
    shown = 0;
    moved = true;
}
pub fn pan(distance: i32) void {
    shown = @mod(shown + distance, height);
    moved = true;
}
fn put(x: i32, y: i32, w: i32, h: i32, offset: u64) void {
    if (!ring) return send(0x105, x, y, w, h, offset, 1);
    var at = @mod(y + shown, height) - height;
    while (at < height * 2) : (at += height) {
        const top = @max(at, 0);
        const bottom = @min(at + h, height * 2);
        // El texto nunca queda partido (sus filas son divisores de la altura) y en un
        // relleno todas las líneas son iguales: el origen no cambia al recortar.
        if (top < bottom) send(0x105, x, top, w, bottom - top, offset, 1);
    }
}

pub fn fill(area: Rect, color: Solid) void {
    const r = @max(area, clip);
    const w = -@as(i32, r[0]) - r[2];
    if (w <= 0) return;
    const offset = band_bytes + @as(u64, @intFromEnum(color)) * solid_rows * stride;
    var y: i32 = r[1];
    while (true) : (y += solid_rows) {
        const h = -r[3] - y;
        if (h <= 0) return;
        put(r[0], y, w, @min(h, solid_rows), offset);
    }
}

/// Dibuja solo las letras que caen en el recorte, de dos en dos: 12 píxeles son tres
/// registros vectoriales justos. Las envía con una orden.
pub fn text(x: i32, y: i32, s: []const u8, ink: u32, paper: Solid) void {
    // El recorte, visto desde la esquina del texto.
    const inside = @max(clip -% rect(x, y, x, y), Rect{ 0, 0, -30000, -band_rows });
    const h = -@as(i32, inside[3]) - inside[1];
    const from = @as(u32, @intCast(inside[0])) / 6;
    const to = @min(s.len, @as(u32, @intCast(@max(5 - @as(i32, inside[2]), 0))) / 6);
    if (h <= 0 or from >= to) return;
    const size: u32 = @intCast((to - from) * 6);
    if (band_x + (size + 11) / 12 * 12 > pitch) { // la última pareja se dibuja entera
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
        const g2 = glyph(s.ptr[i + 1]);
        const pair: @Vector(16, u8) = @bitCast([2]u64{ g | g2 << 48, g2 >> 16 });
        const wide: [4]V = @bitCast(@as(@Vector(16, u32), pair));
        var bit: V = @splat(1);
        var line = out;
        inline for (0..band_rows) |_| {
            line[0..4].* = pick(wide[0], bit, f, b);
            line[4..8].* = pick(wide[1], bit, f, b);
            line[8..12].* = pick(wide[2], bit, f, b);
            bit += bit;
            line += pitch;
        }
        out += 12;
    }
    // Recortar es enviar menos: la GPU admite cualquier rectángulo de la banda.
    const l: i32 = inside[0];
    const r = @min(@as(i32, @intCast(to * 6)), -@as(i32, inside[2]));
    const skip: u32 = @intCast(l - @as(i32, @intCast(from * 6)) + @as(i32, inside[1]) * pitch);
    const offset = (band_x + skip) * 4;
    band_x += size;
    put(x + l, y + inside[1], r - l, h, offset);
}
const V = @Vector(4, u32);
/// Tinta donde la columna tiene ese bit, papel donde no. El compilador usa una
/// instrucción más por registro.
inline fn pick(columns: V, bit: V, ink: V, paper: V) V {
    return asm (
        \\cmtst %[m].4s, %[c].4s, %[t].4s
        \\bsl %[m].16b, %[i].16b, %[p].16b
        : [m] "=&w" (-> V),
        : [c] "w" (columns),
          [t] "w" (bit),
          [i] "w" (ink),
          [p] "w" (paper),
    );
}
const zero: V = @splat(0);
/// Seis columnas de un byte; la sexta es la separación.
inline fn glyph(c: u8) u64 {
    const code = c -% font.first;
    const g = &font.table[if (code < font.table.len) code else '?' - font.first];
    return @as(*align(1) const u32, @ptrCast(g)).* | @as(u64, g[4]) << 32;
}

pub fn begin() void {
    if (queue.done() == next) band_x = 0;
    if (moved) send(0x103, 0, shown, width, height, 1 << 32, 0);
    moved = false;
}
/// Enseña el recorte. No espera: la CPU sigue mientras la GPU trabaja.
pub fn flush() void {
    send(0x104, clip[0], clip[1] + shown, -@as(i32, clip[0]) - clip[2], -@as(i32, clip[1]) - clip[3], 1, 0);
}
