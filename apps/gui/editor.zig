const client = @import("client.zig");
const protocol = @import("protocol.zig");
const editor = @import("editor_model.zig");
const App = struct {
    state: editor.Editor = .{},
    fn save(s: *App) bool {
        const path: []const u8 = "/note.txt";
        const fd = client.nano_call(3, @intFromPtr(path.ptr), path.len, 14);
        if (fd < 0) return false;
        const written = client.nano_call(1, @intCast(fd), @intFromPtr(&s.state.data), s.state.len);
        const closed = client.nano_call(4, @intCast(fd), 0, 0);
        return written == @as(i64, @intCast(s.state.len)) and closed == 0;
    }
    pub fn init(s: *App, v: *protocol.View) void {
        s.state.view(v);
    }
    pub fn key(s: *App, code: u16, v: *protocol.View) void {
        if (code == 60) {
            s.state.saved = s.save();
            s.state.view(v);
            if (!s.state.saved) v.set(2, "SAVE ERROR");
        } else {
            s.state.edit(code);
            s.state.view(v);
        }
    }
};
export fn _start() callconv(.c) noreturn {
    var app = App{};
    client.run(2, &app);
}
