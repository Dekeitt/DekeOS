//! Saneado de RAM de arranque: una página ya validada como libre.
//! No depende de MMU, SIMD, tamaño de línea de caché ni instrucciones DC ZVA.
const page_size = 4096;

/// noinline: auditar la rutina real de cada variante en el ELF de CI.
/// Los stores volátiles fuerzan el ancho de 64 bits en ReleaseSmall y evitan
/// que el compilador los convierta otra vez en un memset byte a byte.
/// No significa MMIO: el llamante proporciona RAM alineada y reclamable.
pub noinline fn clearPage(comptime by_word: bool, page: *align(8) [page_size]u8) void {
    if (by_word) {
        const words: [*]volatile u64 = @ptrCast(page);
        for (0..page_size / @sizeOf(u64)) |i| words[i] = 0;
    } else {
        @memset(page, 0);
    }
}

test "saneado completo y límites de ambos backends" {
    const t = @import("std").testing;
    var pages: [3][page_size]u8 align(8) = undefined;
    inline for (.{ false, true }) |by_word| {
        for (&pages) |*page| @memset(page, 0xa5);
        clearPage(by_word, &pages[1]);
        for (pages[0]) |v| try t.expectEqual(@as(u8, 0xa5), v);
        for (pages[1]) |v| try t.expectEqual(@as(u8, 0), v);
        for (pages[2]) |v| try t.expectEqual(@as(u8, 0xa5), v);
    }
}
