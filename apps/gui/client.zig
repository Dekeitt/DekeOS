//! Bucle de cliente común. Cada raíz ELF enlaza solo su propio modelo.
const protocol = @import("protocol.zig");
pub extern fn nano_call(u64, u64, u64, u64) i64;
var marker: u64 = 0x4e414e4f;
pub fn exit(status: u64) noreturn {
    _ = nano_call(2, status, 0, 0);
    unreachable;
}
pub fn run(id: u64, app: anytype) noreturn {
    if (@as(*volatile u64, &marker).* != 0x4e414e4f) exit(1);
    var view = protocol.View{};
    // Pruebas reales de derechos: dibujo/presentar/entrada solo compositor,
    // ruta prohibida cliente-cliente, puntero EL1, recepción inválida.
    const other: u64 = if (id == 2) 3 else 2;
    if (nano_call(10, @intFromPtr(&view), 1, 0) != -13 or
        nano_call(11, 0, 0, 0) != -13 or nano_call(12, 0, 0, 0) != -13 or
        nano_call(8, other, @intFromPtr(&view), @sizeOf(protocol.View)) != -13 or
        nano_call(8, 1, 0x0a000000, @sizeOf(protocol.View)) != -14 or
        nano_call(13, 1, 0x0a000000, 2) != -14) exit(2);
    app.init(&view);
    while (true) {
        const sent = nano_call(8, 1, @intFromPtr(&view), @sizeOf(protocol.View));
        if (sent == -32) exit(0);
        if (sent != @sizeOf(protocol.View)) exit(3);
        var event: u16 = 0;
        const got = nano_call(13, 1, @intFromPtr(&event), @sizeOf(u16));
        if (got == -32) exit(0);
        if (got != @sizeOf(u16)) exit(4);
        view = .{};
        app.key(event, &view);
    }
}
