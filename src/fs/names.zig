//! Comparación de nombres de archivo. std.mem.eql escoge palabras o vectores según el
//! tamaño y genera una copia por alineación (1,3 KB en la imagen persistente);
//! aquí solo hay nombres cortos.
pub noinline fn eql(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (x != y) return false;
    return true;
}

test "igualdad: longitudes, primer y último byte, vacío" {
    const t = @import("std").testing;
    try t.expect(eql("", ""));
    try t.expect(eql("nano", "nano"));
    try t.expect(!eql("nano", "nanos") and !eql("nanos", "nano"));
    try t.expect(!eql("xano", "nano") and !eql("nanx", "nano"));
}
