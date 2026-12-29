//! ABI compartida por los cuatro ELF de la sesión gráfica.
//! No hay punteros en mensajes, ni nombres de propietario aportados por EL0.
pub const max_cols = 20;
pub const rows = 3;
pub const View = extern struct {
    text: [rows][max_cols]u8 = [_][max_cols]u8{[_]u8{' '} ** max_cols} ** rows,
    /// Cursor: 0 si no se dibuja; si no, 1 + fila * max_cols + columna.
    caret: u32 = 0,
    pub fn set(v: *View, row: usize, text: []const u8) void {
        @memset(&v.text[row], ' ');
        for (text[0..@min(max_cols, text.len)], 0..) |c, i|
            v.text[row][i] = if (c >= 32 and c <= 126) c else ' ';
    }
    pub fn valid(v: *const View) bool {
        if (v.caret > (rows - 1) * max_cols) return false; // la última fila es de estado
        for (v.text) |row| {
            for (row) |c| if (c < 32 or c > 126) return false;
        }
        return true;
    }
};
comptime {
    if (@sizeOf(View) != 64) @compileError("GUI message ABI");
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
test "vista acotada y caracteres normalizados" {
    const t = @import("std").testing;
    var v = View{};
    v.set(0, "HI\n\xff");
    try t.expect(v.valid());
    try t.expectEqualStrings("HI  ", v.text[0][0..4]);
    v.caret = 40;
    try t.expect(v.valid());
    v.caret = 41;
    try t.expect(!v.valid());
    try t.expectEqual(@as(?u8, 'A'), ascii(30));
    try t.expectEqual(@as(?u8, '+'), ascii(78));
}
