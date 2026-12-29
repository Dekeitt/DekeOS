const client = @import("client.zig");
const protocol = @import("protocol.zig");
const options = @import("gui_options");
const editor = @import("editor_model.zig");
// En .bss, detrás de .data: ambas caben en la misma página.
var buffer: [if (options.persistent) 4000 else 512]u8 = undefined;
const chunk = 256;
const App = struct {
    state: editor.Editor = .{ .data = &buffer },
    /// Sin haber leído la nota no se guarda: se perdería lo que contiene.
    loaded: bool = false,
    const path: []const u8 = "/note.txt";
    fn load(s: *App) bool {
        const opened = client.nano_call(3, @intFromPtr(path.ptr), path.len, 1);
        if (opened == -2) return true; // aún no existe; guardar la crea
        if (opened < 0) return false;
        const fd: u64 = @intCast(opened);
        // Comprueba EFAULT sin consumir offset y rango inválido en la ABI real.
        if (options.persistent and (client.nano_call(5, fd, 0x0a000000, 1) != -14 or
            client.nano_call(5, fd, 0, chunk + 1) != -90 or
            client.nano_call(3, @intFromPtr(path.ptr), path.len, 15) != -13)) client.exit(7);
        var len: usize = 0;
        const ok = while (true) {
            var bytes: [chunk]u8 = undefined;
            const got = client.nano_call(5, fd, @intFromPtr(&bytes), bytes.len);
            if (got == 0) break true;
            if (got < 0 or got > buffer.len - len) break false; // no cabe entera
            const amount: usize = @intCast(got);
            @memcpy(buffer[len..][0..amount], bytes[0..amount]);
            len += amount;
        };
        if (client.nano_call(4, fd, 0, 0) != 0 or !ok) return false;
        s.state.loaded(len) catch return false;
        return true;
    }
    /// Reemplaza la nota entera; en FAT16 nada cambia hasta que close confirma.
    fn save(s: *App) bool {
        if (!s.loaded) return false;
        const opened = client.nano_call(3, @intFromPtr(path.ptr), path.len, 14);
        if (opened < 0) return false;
        const fd: u64 = @intCast(opened);
        if (options.persistent and (client.nano_call(1, fd, 0x0a000000, 1) != -14 or
            client.nano_call(1, fd, @intFromPtr(&buffer), chunk + 1) != -90)) client.exit(8);
        var rest = s.state.text();
        while (rest.len != 0) {
            const amount = @min(rest.len, chunk);
            // Tras un error de escritura, cerrar descarta el reemplazo.
            if (client.nano_call(1, fd, @intFromPtr(rest.ptr), amount) != @as(i64, @intCast(amount))) break;
            rest = rest[amount..];
        }
        return client.nano_call(4, fd, 0, 0) == 0 and rest.len == 0;
    }
    pub fn init(s: *App, v: *protocol.Page) void {
        s.loaded = s.load();
        if (!s.loaded) s.state.status = .unreadable;
        s.state.view(v);
    }
    pub fn key(s: *App, code: u16, v: *protocol.Page) void {
        if (options.persistent and code == 67) {
            // F9: prueba explícita de reap con un descriptor abierto.
            const fd = client.nano_call(3, @intFromPtr(path.ptr), path.len, 1);
            if (fd < 0) client.exit(9);
            const ptr: *volatile u32 = @ptrFromInt(0x0a000000);
            _ = ptr.*;
            client.exit(10);
        }
        if (code == 60) {
            s.state.status = if (s.save()) .saved else .failed;
        } else s.state.edit(code);
        s.state.view(v);
    }
};
export fn _start() callconv(.c) noreturn {
    var app = App{};
    client.run(2, protocol.Page, &app);
}
