//! Comprobar que una página está a cero. Quien la entrega a EL0 o a un dispositivo
//! es quien la limpia; esto solo lo verifica.
const page_size = 4096;

/// Lectura volátil: comprueba la memoria, no lo que el compilador recuerde de
/// un memset anterior.
pub fn isZero(page: *align(16) const [page_size]u8) bool {
    const Block = @Vector(8, u64);
    const blocks: *align(16) const volatile [page_size / @sizeOf(Block)]Block = @ptrCast(page);
    var bits: Block = @splat(0);
    for (0..blocks.len) |i| bits |= blocks[i];
    return @reduce(.Or, bits) == 0;
}

test "página a cero: cualquier byte distinto se detecta, los vecinos no cuentan" {
    const t = @import("std").testing;
    var pages: [3][page_size]u8 align(16) = undefined;
    @memset(&pages[0], 0xff);
    @memset(&pages[1], 0);
    @memset(&pages[2], 0xff);
    try t.expect(isZero(&pages[1]));
    for (0..page_size) |i| {
        pages[1][i] = @as(u8, 1) << @as(u3, @truncate(i));
        try t.expect(!isZero(&pages[1]));
        pages[1][i] = 0;
    }
}
