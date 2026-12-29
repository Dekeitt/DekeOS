//! Dos extremos fijos; identidad concedida por el kernel, nunca por EL0.
const std = @import("std");

pub const max_message = 64;
pub const capacity = 2;
pub const Error = error{ Invalid, Access, Closed, Full, TooLarge };
const Message = struct {
    len: usize = 0,
    data: [max_message]u8 align(16) = [_]u8{0} ** max_message,
};
const Queue = struct {
    messages: [capacity]Message = [_]Message{.{}} ** capacity,
    head: usize = 0,
    count: usize = 0,

    fn clear(self: *Queue) void {
        self.* = .{};
    }
};
pub const Mailboxes = struct {
    inbox: [2]Queue = [_]Queue{.{}} ** 2,
    alive: [2]bool = .{ true, true },

    pub fn canSend(self: *const Mailboxes, sender: usize, destination: u64, len: u64) Error!void {
        if (sender >= 2 or destination < 1 or destination > 2) return error.Invalid;
        const dest: usize = @intCast(destination - 1);
        if (sender == dest or !self.alive[sender]) return error.Access;
        if (len == 0) return error.Invalid;
        if (len > max_message) return error.TooLarge;
        if (!self.alive[dest]) return error.Closed;
        if (self.inbox[dest].count == capacity) return error.Full;
    }

    pub fn send(self: *Mailboxes, sender: usize, destination: u64, data: []const u8) Error!void {
        try self.canSend(sender, destination, data.len);
        const queue = &self.inbox[@intCast(destination - 1)];
        const message = &queue.messages[(queue.head + queue.count) % capacity];
        @memcpy(message.data[0..data.len], data);
        message.len = data.len;
        queue.count += 1;
    }

    // Peek no consume: insuficiente capacidad o EFAULT no altera la cola.
    pub fn peek(self: *const Mailboxes, receiver: usize, cap: u64) Error!?[]const u8 {
        if (receiver >= 2 or !self.alive[receiver] or cap == 0) return error.Invalid;
        if (cap > max_message) return error.TooLarge;
        const queue = &self.inbox[receiver];
        if (queue.count == 0) {
            if (!self.alive[1 - receiver]) return error.Closed;
            return null;
        }
        const msg = &queue.messages[queue.head];
        if (cap < msg.len) return error.TooLarge;
        return msg.data[0..msg.len];
    }

    pub fn consume(self: *Mailboxes, receiver: usize) void {
        const queue = &self.inbox[receiver];
        if (queue.count == 0) unreachable;
        queue.messages[queue.head] = .{};
        queue.head = (queue.head + 1) % capacity;
        queue.count -= 1;
    }

    pub fn retire(self: *Mailboxes, receiver: usize) usize {
        const dropped = self.inbox[receiver].count;
        self.inbox[receiver].clear();
        self.alive[receiver] = false;
        return dropped;
    }
};

test "FIFO, backpressure, identidad e índices completos" {
    const t = std.testing;
    var boxes: Mailboxes = .{};
    try t.expectError(error.Access, boxes.send(0, 1, "x"));
    try t.expectError(error.Invalid, boxes.send(0, (1 << 32) + 2, "x"));
    try t.expectError(error.Invalid, boxes.send(0, 2, ""));
    try t.expectError(error.TooLarge, boxes.canSend(0, 2, max_message + 1));
    try t.expect((try boxes.peek(1, max_message)) == null);
    try boxes.send(0, 2, "first");
    try boxes.send(0, 2, "second");
    try t.expectError(error.Full, boxes.send(0, 2, "third"));
    try t.expectError(error.TooLarge, boxes.peek(1, 1));
    try t.expectEqualStrings("first", (try boxes.peek(1, max_message)).?);
    try t.expectEqualStrings("first", (try boxes.peek(1, max_message)).?);
    boxes.consume(1);
    try boxes.send(0, 2, "third");
    try t.expectEqualStrings("second", (try boxes.peek(1, max_message)).?);
    boxes.consume(1);
    try t.expectEqualStrings("third", (try boxes.peek(1, max_message)).?);
    boxes.consume(1);
    try t.expect((try boxes.peek(1, max_message)) == null);
}

test "cierre descarta inbox propio, deja mensajes enviados y notifica peer" {
    const t = std.testing;
    var boxes: Mailboxes = .{};
    try boxes.send(0, 2, "sent");
    try boxes.send(1, 1, "discard");
    try t.expectEqual(@as(usize, 1), boxes.retire(0));
    try t.expectError(error.Closed, boxes.send(1, 1, "new"));
    try t.expectEqualStrings("sent", (try boxes.peek(1, max_message)).?);
    boxes.consume(1);
    try t.expectError(error.Closed, boxes.peek(1, max_message));
}
