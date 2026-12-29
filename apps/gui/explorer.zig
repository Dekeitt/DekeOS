const client = @import("client.zig");
const protocol = @import("protocol.zig");
const App = struct {
    names: [8][31]u8 = undefined,
    lens: [8]usize = undefined,
    count: usize = 0,
    selected: usize = 0,
    top: usize = 0,
    preview: bool = false,
    fn refresh(s: *App) void {
        s.count = 0;
        s.preview = false;
        for (0..s.names.len) |i| {
            const n = client.nano_call(6, i, @intFromPtr(&s.names[i]), s.names[i].len);
            if (n <= 0 or n > @as(i64, s.names[i].len)) break;
            s.lens[i] = @intCast(n);
            s.count += 1;
        }
        s.selected = @min(s.selected, s.count -| 1);
        s.top = @min(s.top, s.selected);
    }
    fn upper(c: u8) u8 {
        return if (c >= 'a' and c <= 'z') c - 32 else c;
    }
    fn listing(s: *App, v: *protocol.View) void {
        for (0..2) |row| {
            const idx = s.top + row;
            if (idx >= s.count) break;
            var line: [20]u8 = undefined;
            line[0] = if (s.selected == idx) '>' else ' ';
            line[1] = ' ';
            const amount = @min(18,s.lens[idx]);
            for (0..amount) |i| line[i+2] = upper(s.names[idx][i]);
            v.set(row,line[0..amount+2]);
        }
        v.set(2, "F5 REFRESH / ENTER");
    }
    fn open(s: *App, v: *protocol.View) void {
        if (s.selected >= s.count) return;
        var path: [32]u8 = undefined;
        path[0] = '/';
        const len = s.lens[s.selected];
        @memcpy(path[1..len+1],s.names[s.selected][0..len]);
        const fd = client.nano_call(3, @intFromPtr(&path), len+1, 1);
        if (fd < 0) {
            v.set(2,"OPEN ERROR");
            return;
        }
        var buf: [20]u8 = undefined;
        const n = client.nano_call(5,@intCast(fd),@intFromPtr(&buf),buf.len);
        const closed = client.nano_call(4,@intCast(fd),0,0);
        if (n < 0 or n > @as(i64, buf.len) or closed != 0) {
            v.set(2,"READ ERROR");
            return;
        }
        s.preview = true;
        var title: [20]u8 = undefined;
        const title_len = @min(len,title.len);
        for (0..title_len) |i| title[i] = upper(path[i+1]);
        v.set(0,title[0..title_len]);
        const amount: usize = @intCast(n);
        for (buf[0..amount]) |*c| c.* = upper(c.*);
        v.set(1,buf[0..amount]);
        v.set(2,"F5 BACK TO FILES");
    }
    pub fn init(s: *App,v: *protocol.View) void {
        if (client.nano_call(3,0,0,2) != -13) client.exit(5);
        s.refresh();
        s.listing(v);
    }
    pub fn key(s: *App, code: u16,v: *protocol.View) void {
        if (code == 63) s.refresh();
        if (code == 103 and s.selected > 0) {
            s.selected -= 1;
            if (s.selected < s.top) s.top = s.selected;
            s.preview = false;
        }
        if (code == 108 and s.selected + 1 < s.count) {
            s.selected += 1;
            if (s.selected >= s.top + 2) s.top = s.selected - 1;
            s.preview = false;
        }
        s.listing(v);
        if (code == 28 or s.preview) s.open(v);
    }
};
export fn _start() callconv(.c) noreturn {
    var app = App{};
    client.run(4, protocol.View, &app);
}
