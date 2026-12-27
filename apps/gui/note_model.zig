//! Contrato de la nota preasignada: 16 bytes ASCII, padding con espacios.
const std = @import("std");
pub const size = 16;
pub fn length(bytes: []const u8) !usize {
    if (bytes.len != size) return error.NoteSize;
    for (bytes) |c| if (c < 32 or c > 126) return error.NoteChar;
    var n: usize = size;
    while (n > 0 and bytes[n - 1] == ' ') n -= 1;
    return n;
}
pub fn encode(bytes: []const u8) ![size]u8 {
    if (bytes.len > size) return error.NoteSize;
    var result = [_]u8{' '} ** size;
    for (bytes, 0..) |c,i| {
        if (c < 32 or c > 126) return error.NoteChar;
        result[i] = c;
    }
    return result;
}
test "nota fija sin residuo al acortar o borrar" {
    const t = std.testing;
    const bytes = try encode("HI");
    try t.expectEqualStrings("HI              ", &bytes);
    try t.expectEqual(@as(usize,2),try length(&bytes));
    const empty = try encode("");
    try t.expectEqual(@as(usize,0),try length(&empty));
    try t.expectError(error.NoteSize,encode("12345678901234567"));
    try t.expectError(error.NoteSize,length("HI"));
    try t.expectError(error.NoteChar,encode("A\n"));
}
