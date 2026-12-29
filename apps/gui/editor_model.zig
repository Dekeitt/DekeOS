//! Texto de varias líneas con cursor. La ventana enseña dos filas de veinte
//! columnas; las líneas largas se parten. Solo se guarda dónde empieza la primera
//! fila visible: cada tecla mira la línea del cursor, no el texto entero.
const std = @import("std");
const protocol = @import("protocol.zig");
const columns = protocol.max_cols;

pub const Editor = struct {
    data: []u8,
    len: usize = 0,
    /// Posición del cursor y comienzo de la primera fila visible.
    at: usize = 0,
    top: usize = 0,
    status: enum { editing, saved, failed, full, unreadable } = .editing,

    /// Texto recién leído en `data`; el cursor queda al final.
    pub fn loaded(s: *Editor, len: usize) !void {
        for (s.data[0..len]) |c| if (c != '\n' and (c < 32 or c > 126)) return error.NotText;
        s.len = len;
        // Las notas antiguas medían siempre 16 bytes, rellenas con espacios.
        if (len == 16 and std.mem.indexOfScalar(u8, s.text(), '\n') == null)
            s.len = std.mem.trimRight(u8, s.text(), " ").len;
        s.at = s.len;
        const row = s.rowStart(s.at);
        s.top = if (row > 0) s.rowStart(row - 1) else 0; // y la fila anterior
    }
    pub fn text(s: *const Editor) []const u8 {
        return s.data[0..s.len];
    }
    fn rowStart(s: *const Editor, at: usize) usize {
        const line = if (std.mem.lastIndexOfScalar(u8, s.data[0..at], '\n')) |i| i + 1 else 0;
        return at - (at - line) % columns;
    }
    fn nextRow(s: *const Editor, start: usize) ?usize {
        const end = @min(start + columns, s.len);
        if (std.mem.indexOfScalar(u8, s.data[start..end], '\n')) |i| return start + i + 1;
        return if (end - start == columns) end else null;
    }
    /// Última posición del cursor dentro de la fila que empieza en `start`.
    fn rowEnd(s: *const Editor, start: usize) usize {
        return if (s.nextRow(start)) |next| next - 1 else s.len;
    }
    fn scroll(s: *Editor) void {
        const row = s.rowStart(s.at);
        if (row <= s.top) {
            s.top = row;
        } else if (s.nextRow(s.top) != row) s.top = s.rowStart(row - 1);
    }
    fn insert(s: *Editor, c: u8) void {
        if (s.len == s.data.len) {
            s.status = .full;
            return;
        }
        std.mem.copyBackwards(u8, s.data[s.at + 1 .. s.len + 1], s.data[s.at..s.len]);
        s.data[s.at] = c;
        s.len += 1;
        s.at += 1;
        s.status = .editing;
    }
    fn remove(s: *Editor, at: usize) void {
        std.mem.copyForwards(u8, s.data[at .. s.len - 1], s.data[at + 1 .. s.len]);
        s.len -= 1;
        s.at = at;
        s.status = .editing;
    }
    pub fn edit(s: *Editor, code: u16) void {
        if (s.status != .saved) s.status = .editing;
        const row = s.rowStart(s.at);
        switch (code) {
            14 => if (s.at > 0) s.remove(s.at - 1), // retroceso
            111 => if (s.at < s.len) s.remove(s.at), // suprimir
            28, 96 => s.insert('\n'),
            105 => s.at -|= 1,
            106 => s.at = @min(s.at + 1, s.len),
            102 => s.at = row,
            107 => s.at = s.rowEnd(row),
            103 => if (row > 0) {
                const up = s.rowStart(row - 1);
                s.at = @min(up + (s.at - row), s.rowEnd(up));
            },
            108 => if (s.nextRow(row)) |down| {
                s.at = @min(down + (s.at - row), s.rowEnd(down));
            },
            else => if (protocol.ascii(code)) |c| s.insert(c),
        }
        s.scroll();
    }
    pub fn view(s: *const Editor, v: *protocol.View) void {
        const row = s.rowStart(s.at);
        var start: ?usize = s.top;
        for (0..2) |i| {
            const from = start orelse break;
            start = s.nextRow(from);
            var end = start orelse s.len;
            if (end > from and s.data[end - 1] == '\n') end -= 1;
            v.set(i, s.data[from..end]);
            // Detrás de la última letra no hace falta: escribir no repinta más.
            const obvious = s.at == s.len and s.at > row and s.data[s.at - 1] != ' ';
            if (from == row and s.len != 0 and !obvious) v.caret = @intCast(1 + i * columns + (s.at - row));
        }
        v.set(2, switch (s.status) {
            .editing => "F2 SAVE / BACKSPACE",
            .saved => "SAVED NOTE.TXT",
            .failed => "SAVE ERROR",
            .full => "NOTE FULL",
            .unreadable => "NOTE ERROR",
        });
    }
};

const t = std.testing;
fn expectView(s: *const Editor, first: []const u8, second: []const u8, caret: u32) !void {
    var v = protocol.View{};
    s.view(&v);
    try t.expect(v.valid());
    try t.expectEqualStrings(first, std.mem.trimRight(u8, &v.text[0], " "));
    try t.expectEqualStrings(second, std.mem.trimRight(u8, &v.text[1], " "));
    try t.expectEqual(caret, v.caret);
}
test "escribir, partir líneas, límite y borrar" {
    var data: [41]u8 = undefined;
    var s = Editor{ .data = &data };
    try expectView(&s, "", "", 0);
    for (0..20) |_| s.edit(30);
    try expectView(&s, "A" ** 20, "", 21); // la fila llena deja el cursor en la siguiente
    for (0..21) |_| s.edit(48);
    try expectView(&s, "B" ** 20, "B", 0);
    try t.expectEqual(@as(usize, 41), s.len);
    s.status = .saved;
    s.edit(30);
    try t.expect(s.status == .full and s.len == 41);
    s.edit(14);
    try t.expect(s.status == .editing and s.len == 40);
}
test "intro, flechas, inicio, fin y suprimir" {
    var data: [64]u8 = undefined;
    var s = Editor{ .data = &data };
    for ([_]u16{ 30, 48, 28, 46 }) |key| s.edit(key); // AB, C
    try t.expectEqualStrings("AB\nC", s.text());
    try expectView(&s, "AB", "C", 0);
    s.edit(28);
    try expectView(&s, "C", "", 21);
    s.edit(103);
    s.edit(103);
    try expectView(&s, "AB", "C", 1);
    s.edit(107);
    try expectView(&s, "AB", "C", 3);
    s.edit(111); // une las dos líneas
    try t.expectEqualStrings("ABC\n", s.text());
    try expectView(&s, "ABC", "", 3);
    s.edit(105);
    s.edit(32);
    try t.expectEqualStrings("ADBC\n", s.text());
    s.edit(102);
    s.edit(105);
    s.edit(14);
    try t.expectEqualStrings("ADBC\n", s.text());
    s.edit(108);
    s.edit(108);
    try t.expectEqual(s.len, s.at);
}
test "cargar: nota antigua con relleno, texto con saltos y contenido no legible" {
    var data: [64]u8 = undefined;
    var s = Editor{ .data = &data };
    data[0..16].* = "HOLA            ".*;
    try s.loaded(16);
    try t.expectEqualStrings("HOLA", s.text());
    data[0..16].* = "HOLA\nCASA       ".*;
    try s.loaded(16);
    try t.expectEqual(@as(usize, 16), s.len);
    try expectView(&s, "HOLA", "CASA", 32);
    data[0..5].* = "HOLA ".*;
    try s.loaded(5);
    try expectView(&s, "HOLA", "", 6); // detrás de un espacio sí se ve
    data[0..3].* = "A\r\n".*;
    try t.expectError(error.NotText, s.loaded(3));
}
test "teclas al azar contra un modelo ingenuo" {
    var prng = std.Random.DefaultPrng.init(3);
    const random = prng.random();
    const keys = [_]u16{ 30, 48, 57, 28, 14, 111, 103, 108, 105, 106, 102, 107 };
    for (0..60) |_| {
        var data: [150]u8 = undefined;
        var s = Editor{ .data = &data };
        const typing = random.uintLessThan(usize, 80) + 10; // sesgo a escribir o a moverse
        for (0..600) |_| {
            var copy: [150]u8 = undefined;
            @memcpy(copy[0..s.len], s.text());
            const len = s.len;
            const at = s.at;
            const key = if (random.uintLessThan(usize, 100) < typing) keys[random.uintLessThan(usize, 4)] else keys[random.uintLessThan(usize, keys.len)];
            s.edit(key);
            // Texto: solo cambia lo que dice la tecla.
            var expected: std.ArrayList(u8) = .empty;
            defer expected.deinit(t.allocator);
            try expected.appendSlice(t.allocator, copy[0..len]);
            const typed: ?u8 = switch (key) { 30 => 'A', 48 => 'B', 57 => ' ', 28 => '\n', else => null };
            if (typed) |c| {
                if (len < data.len) try expected.insert(t.allocator, at, c);
            } else if (key == 14 and at > 0) {
                _ = expected.orderedRemove(at - 1);
            } else if (key == 111 and at < len) _ = expected.orderedRemove(at);
            try t.expectEqualStrings(expected.items, s.text());
            // Filas: partir todo el texto desde el principio.
            var starts: [160]usize = undefined;
            var count: usize = 1;
            starts[0] = 0;
            var column: usize = 0;
            for (s.text(), 0..) |c, i| {
                column += 1;
                // Una fila llena se parte antes de mirar si sigue un salto.
                if (c == '\n' or column == columns) {
                    starts[count] = i + 1;
                    count += 1;
                    column = 0;
                }
            }
            var row: usize = 0;
            while (row + 1 < count and starts[row + 1] <= s.at) row += 1;
            const top = std.mem.indexOfScalar(usize, starts[0..count], s.top) orelse return error.TopNotARow;
            try t.expect(row == top or row == top + 1);
            var v = protocol.View{};
            s.view(&v);
            for (0..2) |i| {
                const from = if (top + i < count) starts[top + i] else s.len;
                const to = if (top + i + 1 < count) starts[top + i + 1] else s.len;
                var line: [columns]u8 = [_]u8{' '} ** columns;
                for (s.text()[from..to], 0..) |c, j| if (c != '\n') {
                    line[j] = c;
                };
                try t.expectEqualStrings(&line, &v.text[i]);
            }
            const column_at = s.at - starts[row];
            if (v.caret != 0) try t.expectEqual(1 + (row - top) * columns + column_at, v.caret) else try t.expect(s.at == s.len);
        }
    }
}
