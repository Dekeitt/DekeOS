//! Tiempo transcurrido según el contador físico modular, no según las IRQ.
pub fn elapsedTicks(now: u64, origin: u64, quantum: u64) u64 {
    return (now -% origin) / quantum;
}

test "reloj sin IRQ y límites de quantum" {
    const t = @import("std").testing;
    try t.expectEqual(@as(u64, 0), elapsedTicks(1009, 1000, 10));
    try t.expectEqual(@as(u64, 1), elapsedTicks(1010, 1000, 10));
    try t.expectEqual(@as(u64, 99), elapsedTicks(1999, 1000, 10));
}
test "resta modular al envolver el contador" {
    const t = @import("std").testing;
    try t.expectEqual(@as(u64, 2), elapsedTicks(15, @as(u64, 0xffffffffffffffff)-4, 10));
}
