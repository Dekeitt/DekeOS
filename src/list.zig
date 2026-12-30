//! Las ocho notas. El título es la primera línea de cada una: no hay nombres que gestionar.
const disk = @import("disk.zig");
const draw = @import("draw.zig");
const main = @import("main.zig");

pub fn key(code: u16) void {
    switch (code) {
        103 => main.openNote((disk.session.note + 7) % 8),
        108 => main.openNote((disk.session.note + 1) % 8),
        else => {},
    }
}
pub fn click(y: i32) void {
    const row = @divFloor(y - 16, 10);
    if (row >= 0 and row < disk.notes) main.openNote(@intCast(row));
}
pub fn damageRow(i: u8) void {
    if (main.full()) return;
    const o = main.origin(.list);
    const y = o.y + 15 + @as(i32, i) * 10;
    main.damage(draw.rect(o.x + 3, y, o.x + 122, y + 10));
}
pub fn paint(x: i32, y: i32) void {
    for (&disk.session.notes, 0..) |*n, i| {
        const at = y + 17 + @as(i32, @intCast(i * 10));
        const open = i == disk.session.note;
        const paper: draw.Solid = if (open) .dim else .panel;
        if (open) draw.fill(draw.rect(x + 3, at - 2, x + 122, at + 8), .dim);
        const ink: u32 = if (open) 0xe8eef5 else 0x9fb0c6;
        draw.text(x + 6, at, "12345678"[i..][0..1], ink, paper);
        var size: usize = 0;
        while (size < n.title.len and n.title[size] != 0) size += 1;
        draw.text(x + 18, at, if (n.len == 0) "-" else n.title[0..size], ink, paper);
    }
}
