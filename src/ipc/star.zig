//! Tres canales de dos extremos del hito 12, identidad concedida por EL1.
//! Índices internos 0=servidor, 1..3=clientes; IDs públicos 1..4.
const mailbox = @import("mailbox.zig");
const std = @import("std");
pub const clients = 3;
pub const count = clients + 1;
pub const max_message = mailbox.max_message;
pub const Error = mailbox.Error;
const Route = struct { channel: usize, side: usize };
fn route(sender: usize, peer_id: u64) Error!Route {
    if (sender >= count or peer_id == 0 or peer_id > count) return error.Invalid;
    const peer: usize = @intCast(peer_id - 1);
    if (sender == peer or (sender != 0 and peer != 0)) return error.Access;
    return .{ .channel = if (sender == 0) peer - 1 else sender - 1, .side = if (sender == 0) 0 else 1 };
}
pub const Star = struct {
    channels: [clients]mailbox.Mailboxes = [_]mailbox.Mailboxes{.{}} ** clients,
    pub fn canSend(s: *const Star, from: usize, to: u64, len: u64) Error!void {
        const r = try route(from, to);
        try s.channels[r.channel].canSend(r.side, 2 - r.side, len);
    }
    pub fn send(s: *Star, from: usize, to: u64, data: []const u8) Error!void {
        const r = try route(from, to);
        try s.channels[r.channel].send(r.side, 2 - r.side, data);
    }
    pub fn peek(s: *const Star, receiver: usize, from: u64, cap: u64) Error!?[]const u8 {
        const r = try route(receiver, from);
        return s.channels[r.channel].peek(r.side, cap);
    }
    pub fn consume(s: *Star, receiver: usize, from: u64) void {
        const r = route(receiver, from) catch unreachable;
        s.channels[r.channel].consume(r.side);
    }
    pub fn retire(s: *Star, who: usize) usize {
        if (who != 0) return s.channels[who - 1].retire(1);
        var discarded: usize = 0;
        for (&s.channels) |*channel| discarded += channel.retire(0);
        return discarded;
    }
};
test "canales independientes, propietario no falsificable y FIFO" {
    const t = std.testing;
    var s: Star = .{};
    try t.expectError(error.Access, s.send(1, 3, "no"));
    try t.expectError(error.Access, s.peek(2, 2, 64));
    try t.expectError(error.Invalid, s.send(0, 0x100000002, "no"));
    try s.send(1, 1, "editor");
    try s.send(2, 1, "calc");
    try s.send(1, 1, "second");
    try t.expectError(error.Full, s.send(1, 1, "third"));
    try t.expectEqualStrings("calc", (try s.peek(0, 3, 64)).?);
    s.consume(0, 3);
    try t.expectError(error.TooLarge, s.peek(0, 2, 1));
    try t.expectEqualStrings("editor", (try s.peek(0, 2, 64)).?);
    s.consume(0, 2);
    try t.expectEqualStrings("second", (try s.peek(0, 2, 64)).?);
    try t.expect((try s.peek(0, 4, 64)) == null);
}
test "retiro individual no corta los demás clientes" {
    const t = std.testing;
    var s: Star = .{};
    try s.send(2, 1, "last");
    try s.send(0, 3, "discard");
    try t.expectEqual(@as(usize, 1), s.retire(2));
    try t.expectEqualStrings("last", (try s.peek(0, 3, 64)).?);
    s.consume(0, 3);
    try t.expectError(error.Closed, s.peek(0, 3, 64));
    try s.send(0, 2, "ok");
    try t.expectEqualStrings("ok", (try s.peek(1, 1, 64)).?);
    _ = s.retire(0);
    s.consume(1, 1);
    try t.expectError(error.Closed, s.peek(1, 1, 64));
    try t.expectError(error.Closed, s.send(3, 1, "no"));
}
