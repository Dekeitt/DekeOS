// Replaces only the experimental EL0 demo in an isolated source tree.
extern fn nano_call(u64, u64, u64, u64) i64;
var cells: [256]u16 = undefined;
var seed: u16 = 1;

fn output(s: []const u8) void {
    var i: usize = 0;
    while (i < s.len) {
        const n = nano_call(1, 1, @intFromPtr(s.ptr + i), s.len - i);
        if (n == -11) continue;
        if (n <= 0) unreachable;
        i += @intCast(n);
    }
}
fn number(value: u16) void {
    var buf: [5]u8 = undefined;
    var n = value;
    var i: usize = buf.len;
    while (true) {
        i -= 1;
        buf[i] = '0' + @as(u8, @intCast(n % 10));
        n /= 10;
        if (n == 0) break;
    }
    output(buf[i..]);
}
export fn _start() callconv(.c) noreturn {
    output("HIST BEGIN CPU\n");
    var x = @as(*volatile u16, &seed).*;
    for (0..100) |_| {
        for (0..10000) |_| x = (x * 13 + 17) & 1023;
    }
    output("HIST CPU ");
    number(x);
    output("\nHIST BEGIN MEM\n");
    var s: u16 = 1;
    const a: *volatile [256]u16 = &cells;
    for (0..127) |r| {
        for (0..256) |i| a[i] = @intCast((i + r) & 1023);
        for (0..256) |i| s = (s * 3 + a[i]) & 1023;
    }
    output("HIST MEM ");
    number(s);
    output("\n");
    _ = nano_call(2, 0, 0, 0);
    unreachable;
}
