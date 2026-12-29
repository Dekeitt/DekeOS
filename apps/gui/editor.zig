const client = @import("client.zig");
const protocol = @import("protocol.zig");
const options = @import("gui_options");
const note = @import("note_model.zig");
const editor = @import("editor_model.zig");
const App = struct {
    state: editor.Editor = .{},
    loaded: bool = false,
    const path: []const u8 = "/note.txt";
    fn load(s: *App) bool {
        const fd = client.nano_call(3, @intFromPtr(path.ptr), path.len, 1);
        if (fd < 0) return false;
        // Comprueba EFAULT sin consumir offset y rango inválido en la ABI real.
        if (client.nano_call(5,@intCast(fd),0x0a000000,1) != -14 or
            client.nano_call(5,@intCast(fd),0,257) != -90 or
            client.nano_call(3,@intFromPtr(path.ptr),path.len,15) != -13) client.exit(7);
        var bytes: [note.size+1]u8 = undefined;
        const got = client.nano_call(5,@intCast(fd),@intFromPtr(&bytes),bytes.len);
        const closed = client.nano_call(4,@intCast(fd),0,0);
        if (got != note.size or closed != 0) return false;
        const len = note.length(bytes[0..note.size]) catch return false;
        @memcpy(s.state.data[0..len],bytes[0..len]);
        s.state.len = len;
        return true;
    }
    fn saveFixed(s: *App) bool {
        if (!s.loaded) return false;
        const bytes = note.encode(s.state.data[0..s.state.len]) catch return false;
        const fd = client.nano_call(3,@intFromPtr(path.ptr),path.len,2);
        if (fd < 0) return false;
        const oversized: [note.size+1]u8 = [_]u8{'X'} ** (note.size+1);
        if (client.nano_call(1,@intCast(fd),0x0a000000,1) != -14 or
            client.nano_call(1,@intCast(fd),@intFromPtr(&oversized),oversized.len) != -28)
            client.exit(8);
        const written = client.nano_call(1,@intCast(fd),@intFromPtr(&bytes),bytes.len);
        const closed = client.nano_call(4,@intCast(fd),0,0);
        return written == note.size and closed == 0;
    }
    fn save(s: *App) bool {
        if (options.persistent) return s.saveFixed();
        const fd = client.nano_call(3, @intFromPtr(path.ptr), path.len, 14);
        if (fd < 0) return false;
        const written = client.nano_call(1, @intCast(fd), @intFromPtr(&s.state.data), s.state.len);
        const closed = client.nano_call(4, @intCast(fd), 0, 0);
        return written == @as(i64, @intCast(s.state.len)) and closed == 0;
    }
    pub fn init(s: *App, v: *protocol.View) void {
        if (options.persistent) s.loaded = s.load();
        s.state.view(v);
        if (options.persistent and !s.loaded) v.set(2,"NOTE ERROR");
    }
    pub fn key(s: *App, code: u16, v: *protocol.View) void {
        if (options.persistent and code == 67) {
            // F9: prueba explícita de reap con un descriptor abierto.
            const fd = client.nano_call(3,@intFromPtr(path.ptr),path.len,1);
            if (fd < 0) client.exit(9);
            const ptr: *volatile u32 = @ptrFromInt(0x0a000000);
            _ = ptr.*;
            client.exit(10);
        }
        if (code == 60) {
            s.state.saved = s.save();
            s.state.view(v);
            if (!s.state.saved) v.set(2, "SAVE ERROR");
        } else {
            if (!options.persistent or s.state.len < note.size or code == 14) s.state.edit(code);
            s.state.view(v);
        }
    }
};
export fn _start() callconv(.c) noreturn {
    var app = App{};
    client.run(2, &app);
}
