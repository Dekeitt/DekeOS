//! ABI compartida por los cuatro ELF de la sesión gráfica.
//! No hay punteros en mensajes, ni nombres de propietario aportados por EL0.
const std = @import("std");
/// Celdas de texto por mensaje. Una ventana mayor viaja en varias partes.
pub const part_cells = 60;
/// Igualdad por palabras: en ReleaseSmall `std.mem.eql` va byte a byte.
pub fn same(a: []align(4) const u8, b: []align(4) const u8) bool {
    for (std.mem.bytesAsSlice(u32, a), std.mem.bytesAsSlice(u32, b)) |x, y| if (x != y) return false;
    return true;
}
/// Contenido de una ventana: `rows` filas, la última de estado.
pub fn Grid(comptime cols: usize, comptime rows: usize) type {
    return extern struct {
        pub const columns = cols;
        /// Filas de contenido, sin la de estado.
        pub const lines = rows - 1;
        pub const parts = cols * rows / part_cells;
        comptime {
            if (parts * part_cells != cols * rows) @compileError("las partes deben llenar la ventana");
            if (cols % 4 != 0) @compileError("una fila debe ser un número entero de palabras");
        }
        text: [rows * cols]u8 align(4),
        /// Cursor: 0 si no se dibuja; si no, 1 + fila * cols + columna.
        caret: u16,
        /// En blanco. Se rellena aquí: un valor por defecto ocuparía otro tanto en
        /// la imagen de cada aplicación.
        pub fn clear(v: *@This()) void {
            @memset(&v.text, ' ');
            v.caret = 0;
        }
        pub fn row(v: *const @This(), index: usize) *const [cols]u8 {
            return v.text[index * cols ..][0..cols];
        }
        pub fn set(v: *@This(), index: usize, text: []const u8) void {
            for (v.text[index * cols ..][0..cols], 0..) |*cell, i|
                cell.* = if (i < text.len and text[i] >= 32 and text[i] <= 126) text[i] else ' ';
        }
    };
}
/// Calculadora y explorador; una sola parte.
pub const View = Grid(20, 3);
/// Editor: catorce filas de texto y la de estado, en seis partes.
pub const Page = Grid(24, 15);
/// Una parte de una ventana. Con `more`, el cliente guarda otras y el compositor
/// las pide enviando la tecla 0; llegan en orden, así que son como mucho `parts`.
pub const Message = extern struct {
    caret: u16 = 0,
    part: u8 = 0,
    more: u8 = 0,
    text: [part_cells]u8 = undefined,
    /// `least`: primera parte admisible en una ventana de `cols` por `rows`.
    pub fn valid(m: *const Message, cols: usize, rows: usize, least: usize) bool {
        if (m.part < least or (@as(usize, m.part) + 1) * part_cells > cols * rows or m.more > 1 or
            m.caret > (rows - 1) * cols) return false; // la última fila es de estado
        for (m.text) |c| if (c < 32 or c > 126) return false;
        return true;
    }
};
comptime {
    if (@sizeOf(Message) != 64) @compileError("GUI message ABI");
}
/// Lo que un cliente ya ha enviado de su ventana, para mandar solo lo que cambia.
pub fn Outbox(comptime G: type) type {
    return struct {
        shown: G,
        from: usize = 0,
        fn changed(o: *const @This(), v: *const G, from: usize) ?usize {
            for (from..G.parts) |part| {
                const at = part * part_cells;
                if (!same(@alignCast(o.shown.text[at..][0..part_cells]), @alignCast(v.text[at..][0..part_cells]))) return part;
            }
            return null;
        }
        /// Siguiente mensaje; si no cambia ningún texto, la parte 0 lleva el cursor.
        pub fn next(o: *@This(), v: *const G, m: *Message) void {
            const part = o.changed(v, o.from) orelse 0;
            const at = part * part_cells;
            m.* = .{ .caret = v.caret, .part = @intCast(part), .more = @intFromBool(o.changed(v, part + 1) != null) };
            @memcpy(&m.text, v.text[at..][0..part_cells]);
            @memcpy(o.shown.text[at..][0..part_cells], &m.text);
            o.from = if (m.more != 0) part + 1 else 0;
        }
    };
}
pub fn ascii(code: u16) ?u8 {
    // Mapa físico de teclado US, sin shift ni Unicode en esta revisión.
    return switch (code) {
        2...10 => @as(u8, @intCast(code - 2)) + '1',
        11 => '0',
        12 => '-',
        13 => '=',
        16...25 => "QWERTYUIOP"[code - 16],
        30...38 => "ASDFGHJKL"[code - 30],
        44...50 => "ZXCVBNM"[code - 44],
        51 => ',',
        52 => '.',
        53 => '/',
        57 => ' ',
        55 => '*',
        74 => '-',
        78 => '+',
        else => null,
    };
}
const t = std.testing;
test "vista acotada y caracteres normalizados" {
    var v: View = undefined;
    v.clear();
    v.set(0, "HI\n\xff");
    try t.expectEqualStrings("HI  ", v.row(0)[0..4]);
    v.set(1, "Z" ** 30);
    try t.expectEqualStrings("Z" ** 20, v.row(1));
    try t.expectEqualStrings(" " ** 20, v.row(2));
    v.set(1, "Q"); // reemplaza la fila entera
    try t.expectEqualStrings("Q" ++ " " ** 19, v.row(1));
    var m = Message{ .text = [_]u8{' '} ** part_cells };
    try t.expect(m.valid(20, 3, 0) and !m.valid(20, 3, 1));
    m.caret = 40;
    try t.expect(m.valid(20, 3, 0));
    m.caret = 41;
    try t.expect(!m.valid(20, 3, 0) and m.valid(24, 15, 0));
    m.part = 1;
    try t.expect(!m.valid(20, 3, 0) and m.valid(24, 15, 0));
    m.part = 6;
    try t.expect(!m.valid(24, 15, 0));
    m.part = 5;
    try t.expect(m.valid(24, 15, 5));
    m.more = 2;
    try t.expect(!m.valid(24, 15, 0));
    m.more = 1;
    m.text[59] = 127;
    try t.expect(!m.valid(24, 15, 0));
    try t.expectEqual(@as(?u8, 'A'), ascii(30));
    try t.expectEqual(@as(?u8, '+'), ascii(78));
}
test "partes: solo las que cambian, en orden, y reconstruyen la ventana" {
    var prng = std.Random.DefaultPrng.init(34);
    const random = prng.random();
    var out = Outbox(Page){ .shown = undefined };
    out.shown.clear();
    var seen: Page = undefined;
    seen.clear();
    for (0..500) |round| {
        var v = seen;
        // Desde nada hasta la ventana entera.
        const amounts = [_]usize{ 0, 1, 3, 40, 2000 };
        const changes = amounts[round % 5];
        for (0..changes) |_| v.text[random.uintLessThan(usize, v.text.len)] = random.intRangeAtMost(u8, ' ', '~');
        v.caret = random.uintAtMost(u16, 336);
        var expected: usize = 0;
        for (0..Page.parts) |part| expected += @intFromBool(!std.mem.eql(u8, seen.text[part * 60 ..][0..60], v.text[part * 60 ..][0..60]));
        var least: usize = 0;
        var sent: usize = 0;
        while (true) {
            var m: Message = undefined;
            out.next(&v, &m);
            sent += 1;
            try t.expect(m.valid(24, 15, least));
            try t.expectEqual(v.caret, m.caret);
            @memcpy(seen.text[@as(usize, m.part) * 60 ..][0..60], &m.text);
            if (m.more == 0) break;
            least = m.part + 1;
        }
        try t.expectEqual(@max(1, expected), sent);
        try t.expectEqualStrings(&v.text, &seen.text);
    }
}
