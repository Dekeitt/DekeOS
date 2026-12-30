//! Persistencia sin sistema de archivos: el disco guarda la sesión, no archivos.
//!
//!   sector 0 y 1     dos copias de la sesión; manda la válida más reciente
//!   desde el 8       8 notas con dos huecos de 4 KiB cada una
//!
//! Guardar escribe la nota en el hueco que NO está en uso y después la sesión que apunta a
//! ella. Un corte en cualquier momento deja la sesión anterior intacta. No se negocia
//! FLUSH: con eso VirtIO obliga a que cada escritura terminada sea duradera.
const hw = @import("hw.zig");

pub const notes = 8;
pub const capacity = 4096;

pub const Note = extern struct { crc: u32, len: u16, slot: u16, title: [16]u8 };
pub const Point = extern struct { x: i16, y: i16 };
/// Todo lo que el sistema recuerda, en un sector.
pub const Session = extern struct {
    crc: u32,
    serial: u32,
    notes: [notes]Note,
    windows: [3]Point,
    order: [3]u8, // de atrás adelante
    note: u8, // la abierta
    cursor: u16,
    top: u16,
    total: i64 align(4),
    entry: i64 align(4),
    operator: u8,
    fresh: u8,
    failed: u8,
    full: u8, // el editor ocupa la pantalla; en discos anteriores es cero
    unused: [512 - 240]u8,
};
comptime {
    if (@sizeOf(Session) != 512) @compileError("la sesión ocupa un sector");
}

var session_storage: Session align(16) = undefined;
pub const session = &session_storage;
var text_storage: [capacity + 64]u8 align(16) linksection(".pixels") = undefined; // margen para leer de 16 en 16 una fila de 52 letras
pub const text = &text_storage;
pub var len: usize = undefined;
pub var present: bool = undefined;

var dev: usize = undefined;
var queue: hw.Queue(4) = undefined;
var header: extern struct { kind: u32, reserved: u32, sector: u64 } = undefined;
var status: u8 = undefined;

/// Una petición en vuelo. La primera lectura se lanza al arrancar, a la vez que la GPU.
fn start(kind: u32, sector: u64, address: u64, size: usize) void {
    header.kind = kind;
    header.sector = sector;
    const flags: u16 = if (kind == 0) 3 else 1;
    queue.desc[0] = .{ .addr = hw.physical(&header), .len = 16, .flags = 1, .next = 1 };
    queue.desc[1] = .{ .addr = address, .len = @intCast(size), .flags = flags, .next = 2 };
    queue.desc[2] = .{ .addr = hw.physical(&status), .len = 1, .flags = 2, .next = 0 };
    queue.publish(queue.avail.idx +% 1);
    queue.kick(dev, 0);
}
fn finish() bool {
    while (queue.done() != queue.avail.idx) hw.waitBusy();
    return @as(*volatile u8, &status).* == 0;
}

pub fn init(base: usize) void {
    dev = base;
    present = true;
    hw.open(base);
    queue.setup(base, 0);
    hw.run(base);
    start(0, 0, hw.physical(text), 1024);
}

fn checksum(bytes: []align(8) const u8) u32 {
    var c: u32 = 0xffffffff;
    const words: [*]const u64 = @ptrCast(bytes.ptr);
    for (0..bytes.len / 8) |i| c = asm ("crc32cx %[out:w], %[c:w], %[v]"
        : [out] "=r" (-> u32),
        : [c] "r" (c),
          [v] "r" (words[i]),
    );
    for (bytes[bytes.len & ~@as(usize, 7) ..]) |b| c = asm ("crc32cb %[out:w], %[c:w], %[v:w]"
        : [out] "=r" (-> u32),
        : [c] "r" (c),
          [v] "r" (@as(u32, b)),
    );
    return ~c;
}
inline fn sessionSum(s: *const Session) u32 {
    const bytes: *align(16) const [512]u8 = @ptrCast(@alignCast(s));
    return checksum(bytes[8..]) ^ s.serial ^ 0x64656b65; // «deke»
}

/// Recupera la última sesión válida. Un disco sin ninguna no es de dekeOS (o está dañado)
/// y no se escribe nunca: los crea tools/disk.py.
pub fn restore() void {
    if (!present or !finish()) return;
    present = false;
    const copies: *const [2]Session = @ptrCast(@alignCast(text));
    var best: ?*const Session = null;
    for (copies) |*c| {
        if (c.crc != sessionSum(c)) continue;
        if (best) |b| if (@as(i32, @bitCast(c.serial -% b.serial)) < 0) continue;
        best = c;
    }
    const Block = [32]@Vector(16, u8);
    const from: *const Block = @ptrCast(@alignCast(best orelse return));
    for (from, @as(*Block, @ptrCast(@alignCast(session)))) |*a, *b| b.* = a.*;
    present = true;
}

fn place(note: usize, slot: usize) u64 {
    return 8 + (note * 2 + (slot & 1)) * 8;
}
/// Pide la nota abierta; `loaded` espera a que llegue. Entre las dos se puede trabajar.
pub fn load() void {
    const n = &session.notes[session.note];
    len = @min(n.len, capacity);
    if (!present) len = 0;
    if (len != 0) start(0, place(session.note, n.slot), hw.physical(text), len + 511 & ~@as(usize, 511));
}
/// Si el contenido no es el que se guardó, no se muestra.
pub fn loaded() bool {
    if (len == 0) return present;
    if (finish() and checksum(text[0..len]) == session.notes[session.note].crc) return true;
    len = 0;
    return false;
}
/// `changed` evita reescribir una nota que no ha cambiado.
pub fn save(changed: bool) bool {
    if (!present) return false;
    const n = &session.notes[session.note];
    const before = n.*;
    if (changed) {
        const slot = n.slot ^ 1;
        if (len != 0) {
            start(1, place(session.note, slot), hw.physical(text), len + 511 & ~@as(usize, 511));
            if (!finish()) return false;
        }
        n.slot = slot;
        n.len = @intCast(len);
        n.crc = checksum(text[0..len]);
        for (&n.title, 0..) |*t, i| {
            const c = if (i < len) text[i] else 0;
            t.* = if (c == '\n' or (i > 0 and n.title[i - 1] == 0)) 0 else c;
        }
    }
    session.serial +%= 1;
    session.crc = sessionSum(session);
    start(1, session.serial & 1, hw.physical(session), 512);
    if (finish()) return true;
    // El disco sigue apuntando a lo anterior: no dar por usado el hueco nuevo.
    n.* = before;
    session.serial -%= 1;
    return false;
}
