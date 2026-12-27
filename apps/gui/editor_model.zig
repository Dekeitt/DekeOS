const protocol = @import("protocol.zig");
pub const Editor = struct {
    data: [40]u8 = undefined,
    len: usize = 0,
    saved: bool = false,
    pub fn edit(s: *Editor, code: u16) void {
        if (code == 14) {
            if (s.len > 0) {
                s.len -= 1;
                s.saved = false;
            }
        } else if (protocol.ascii(code)) |c| {
            if (s.len < s.data.len) {
                s.data[s.len] = c;
                s.len += 1;
                s.saved = false;
            }
        }
    }
    pub fn view(s: *const Editor, v: *protocol.View) void {
        v.set(0, s.data[0..@min(s.len, 20)]);
        if (s.len > 20) v.set(1, s.data[20..s.len]);
        v.set(2, if (s.saved) "SAVED NOTE.TXT" else "F2 SAVE / BACKSPACE");
    }
};
test "editor, límite, backspace y dos filas" {
    const t = @import("std").testing;
    var s = Editor{};
    for (0..41) |_| s.edit(30);
    try t.expectEqual(@as(usize, 40), s.len);
    s.saved = true;
    s.edit(14);
    try t.expect(!s.saved);
    var v = protocol.View{};
    s.view(&v);
    try t.expectEqual(@as(u8, ' '), v.text[1][19]);
    try t.expectEqual(@as(u8, 'A'), v.text[1][18]);
}
