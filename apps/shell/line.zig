//! Editor y parser puros, sin UART, asignación dinámica ni syscalls.
const std = @import("std");

pub const capacity = 96;
pub const Event = enum { none, echo, erase, ready, overflow };
pub const Line = struct {
    bytes: [capacity]u8 = undefined,
    len: usize = 0,
    discarding: bool = false,
    skip_lf: bool = false,

    pub fn push(self: *Line, byte: u8) Event {
        if (self.skip_lf) {
            self.skip_lf = false;
            if (byte == '\n') return .none;
        }
        if (byte == '\r' or byte == '\n') {
            self.skip_lf = byte == '\r';
            return if (self.discarding) .overflow else .ready;
        }
        if (self.discarding) return .none;
        if (byte == 8 or byte == 127) {
            if (self.len == 0) return .none;
            self.len -= 1;
            return .erase;
        }
        if (byte < 32 or byte > 126) return .none;
        if (self.len == capacity) {
            self.discarding = true;
            return .none;
        }
        self.bytes[self.len] = byte;
        self.len += 1;
        return .echo;
    }

    pub fn clear(self: *Line) void {
        self.len = 0;
        self.discarding = false;
    }
    pub fn view(self: *const Line) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Command = union(enum) {
    empty, help, ls, sysinfo, exit, cat: []const u8, run: []const u8, invalid, unknown,
};

pub fn parse(input: []const u8) Command {
    var words = std.mem.tokenizeScalar(u8, input, ' ');
    const name = words.next() orelse return .empty;
    const arg = words.next();
    if (words.next() != null) return .invalid;
    if (std.mem.eql(u8, name, "cat")) return if (arg) |a| .{ .cat = a } else .invalid;
    if (std.mem.eql(u8, name, "run")) return if (arg) |a| .{ .run = a } else .invalid;
    if (arg != null) return .invalid;
    if (std.mem.eql(u8, name, "help")) return .help;
    if (std.mem.eql(u8, name, "ls")) return .ls;
    if (std.mem.eql(u8, name, "sysinfo")) return .sysinfo;
    if (std.mem.eql(u8, name, "exit")) return .exit;
    return .unknown;
}

test "CR LF CRLF y borrado en los límites" {
    const t = std.testing;
    var l: Line = .{};
    try t.expectEqual(Event.none, l.push(8));
    try t.expectEqual(Event.echo, l.push('x'));
    try t.expectEqual(Event.erase, l.push(127));
    try t.expectEqual(Event.none, l.push(27));
    for ("help") |c| try t.expectEqual(Event.echo, l.push(c));
    try t.expectEqual(Event.ready, l.push('\r'));
    try t.expectEqualStrings("help", l.view());
    l.clear();
    try t.expectEqual(Event.none, l.push('\n'));
    try t.expectEqual(Event.ready, l.push('\n'));
}

test "desbordamiento descarta toda la línea y recupera" {
    const t = std.testing;
    var l: Line = .{};
    for (0..capacity) |_| try t.expectEqual(Event.echo, l.push('a'));
    try t.expectEqual(Event.none, l.push('b'));
    try t.expectEqual(Event.none, l.push(8));
    try t.expectEqual(Event.overflow, l.push('\n'));
    l.clear();
    try t.expectEqual(Event.echo, l.push('x'));
    try t.expectEqualStrings("x", l.view());
}

test "parser estricto sin ejecución de prefijos ni argumentos extra" {
    const t = std.testing;
    try t.expect(parse("   ") == .empty);
    try t.expect(parse(" help ") == .help);
    try t.expect(parse("help x") == .invalid);
    try t.expect(parse("cat") == .invalid);
    try t.expect(parse("run demo extra") == .invalid);
    try t.expect(parse("run demo").run.len == 4);
    try t.expectEqualStrings("/welcome.txt", parse(" cat   /welcome.txt ").cat);
    try t.expect(parse("hel") == .unknown);
    try t.expect(parse("ls") == .ls);
    try t.expect(parse("exit") == .exit);
    try t.expect(parse("sysinfo") == .sysinfo);
}
