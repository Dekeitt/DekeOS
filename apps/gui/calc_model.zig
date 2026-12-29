const protocol = @import("protocol.zig");
pub const Calc = struct {
    value: i64 = 0,
    lhs: i64 = 0,
    op: u8 = 0,
    fresh: bool = true,
    result: bool = false,
    failed: bool = false,
    pub fn key(s: *Calc, code: u16) void {
        if (code == 46) {
            s.* = .{};
            return;
        }
        if (s.failed) return;
        const c = protocol.ascii(code) orelse if (code == 28) @as(u8, '=') else return;
        switch (c) {
            '0'...'9' => {
                if (s.fresh or s.result) s.value = 0;
                s.fresh = false;
                s.result = false;
                if (s.value >= 0 and s.value <= 999) s.value = s.value * 10 + c - '0';
            },
            '+', '-', '*', '/' => {
                if (s.op != 0 and !s.fresh) return;
                s.lhs = s.value;
                s.op = c;
                s.fresh = true;
                s.result = false;
            },
            '=' => {
                if (s.op == 0 or s.fresh) return;
                // lhs acotado tras cada ecuación, rhs máximo 9999.
                if (s.op == '/' and s.value == 0) {
                    s.failed = true;
                } else {
                    const value = switch (s.op) {
                        '+' => s.lhs + s.value,
                        '-' => s.lhs - s.value,
                        '*' => s.lhs * s.value,
                        '/' => @divTrunc(s.lhs, s.value),
                        else => unreachable,
                    };
                    if (value < -99999999 or value > 99999999) s.failed = true else s.value = value;
                }
                s.op = 0;
                s.result = true;
                s.fresh = true;
            },
            else => {},
        }
    }
    fn decimal(n: i64, buffer: *[16]u8) []const u8 {
        var value: u64 = @abs(n);
        var i: usize = buffer.len;
        while (true) {
            i -= 1;
            buffer[i] = '0' + @as(u8, @intCast(value % 10));
            value /= 10;
            if (value == 0) break;
        }
        if (n < 0) {
            i -= 1;
            buffer[i] = '-';
        }
        return buffer[i..];
    }
    pub fn view(s: *const Calc, v: *protocol.View) void {
        var buf: [16]u8 = undefined;
        if (s.failed) {
            v.set(0, "ERROR");
        } else {
            v.set(0, decimal(s.value, &buf));
        }
        if (s.op != 0) {
            var line: [18]u8 = undefined;
            const digits = decimal(s.lhs, &buf);
            @memcpy(line[0..digits.len], digits);
            line[digits.len] = ' ';
            line[digits.len + 1] = s.op;
            v.set(1, line[0..digits.len + 2]);
        } else if (s.result and !s.failed) {
            v.set(1, "RESULT");
        }
        v.set(2, "C CLEAR");
    }
};
test "calculadora, suma, división por cero y reset" {
    const t = @import("std").testing;
    var s = Calc{};
    for ([_]u16{ 3, 78, 4, 28 }) |code| s.key(code);
    try t.expectEqual(@as(i64, 5), s.value);
    for ([_]u16{ 53, 11, 28 }) |code| s.key(code);
    try t.expect(s.failed);
    s.key(46);
    try t.expect(!s.failed);
    try t.expectEqual(@as(i64, 0), s.value);
}
test "calculadora resultado con signo y multiplicación" {
    const t = @import("std").testing;
    var s = Calc{};
    for ([_]u16{ 3, 12, 4, 28 }) |code| s.key(code);
    try t.expectEqual(@as(i64, -1), s.value);
    for ([_]u16{ 55, 6, 28 }) |code| s.key(code);
    try t.expectEqual(@as(i64, -5), s.value);
    var v: protocol.View = undefined;
    v.clear();
    s.view(&v);
    try t.expectEqualStrings("-5", v.row(0)[0..2]);
}
