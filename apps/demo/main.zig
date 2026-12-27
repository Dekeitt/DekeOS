//! Aplicación independiente. No posee la capacidad exec ni stdin.
extern fn nano_call(u64, u64, u64, u64) i64;
var marker: u64 = 7;

export fn _start() callconv(.c) noreturn {
    const data: *volatile u64 = &marker;
    const path = "/welcome.txt";
    const name = "demo";
    const message = "DEMO: hola desde EL0\r\n";
    // Abrir deliberadamente sin cerrar para ejercitar el reaper operativo.
    const fd = nano_call(3, @intFromPtr(path.ptr), path.len, 1);
    const denied = nano_call(7, @intFromPtr(name.ptr), name.len, 0);
    var byte: u8 = 0;
    const input = nano_call(5, 0, @intFromPtr(&byte), 1);
    const listing = nano_call(6, 0, @intFromPtr(&byte), 1);
    var status: u64 = 99;
    if (fd == 3 and denied == -38 and input == -9 and listing == -38) {
        var pos: usize = 0;
        while (pos < message.len) {
            const n = nano_call(1, 1, @intFromPtr(message.ptr + pos), message.len - pos);
            if (n == -11) continue;
            if (n <= 0) break;
            pos += @intCast(n);
        }
        if (pos == message.len) status = data.*;
    }
    _ = nano_call(2, status, 0, 0);
    unreachable;
}
