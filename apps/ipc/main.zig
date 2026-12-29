//! Mismo ELF, dos instancias con .data/pila privadas y una hoja compartida.
const std = @import("std");
extern fn nano_call(u64, u64, u64, u64) i64;
extern fn nano_simd_call(u64, u64, u64, u64, seed: u64) i64;
extern fn nano_simd_residue() u64;
var private: u64 = 0x1234;
const shared: *volatile u64 = @ptrFromInt(0xfffffffffe1fc000);
const stamp: u64 = 0x4e414e4f;

fn exit(status: u64) noreturn {
    _ = nano_call(2, status, 0, 0);
    unreachable;
}
fn require(ok: bool, number: u64) void {
    if (!ok) exit(number);
}
fn send(id: u64, bytes: []const u8) i64 {
    return nano_call(8, id, @intFromPtr(bytes.ptr), bytes.len);
}
fn receive(bytes: []u8, block: bool) i64 {
    return nano_call(9, @intFromPtr(bytes.ptr), bytes.len, @intFromBool(block));
}
/// Recibir, casi siempre bloqueando, con todos los registros SIMD altos vivos.
fn expect(bytes: []u8, message: []const u8, number: u64) void {
    require(nano_simd_call(9, @intFromPtr(bytes.ptr), bytes.len, 1, private << 32 | number) == @as(i64, @intCast(message.len)), number);
    require(std.mem.eql(u8, bytes[0..message.len], message), number);
}
fn waitTicks() void {
    const start = nano_call(0, 1, 0, 0);
    // Únicamente para provocar preempción real desde EL0, no para el IPC.
    while (true) {
        const now = nano_simd_call(0, 1, 0, 0, private << 32 | 7);
        require(now >= start, 94);
        if (now - start >= 2) return;
    }
}
fn output(bytes: []const u8) void {
    var pos: usize = 0;
    while (pos < bytes.len) {
        const n = nano_call(1, 1, @intFromPtr(bytes.ptr + pos), bytes.len - pos);
        if (n == -11) continue;
        require(n > 0, 90);
        pos += @intCast(n);
    }
}
export fn _start(id: u64, mode: u64) callconv(.c) noreturn {
    require(nano_simd_residue() == 0, 95);
    const cell: *volatile u64 = &private;
    require(cell.* == 0x1234, 91);
    cell.* = id * 111;
    var buffer: [64]u8 = undefined;
    const path = "/welcome.txt";
    require(nano_call(3, @intFromPtr(path.ptr), path.len, 1) == 3, 92);
    if (id == 1) {
        require(receive(&buffer, false) == -11, 40);
        // The entire requested range must be valid even when the queue is empty.
        require(nano_call(9, 0xfffffffffe1feffc, 64, 1) == -14, 108);
        require(send(1, "self") == -13, 41);
        require(send(3, "bad") == -22, 42);
        require(nano_call(8, 2, 0, 3) == -14, 43);
        require(nano_call(8, 2, @intFromPtr(shared), 1) == -14, 44);
        require(nano_call(8, 2, @intFromPtr(&buffer), 65) == -90, 45);
        require(send(2, "one") == 3, 46);
        require(send(2, "two") == 3, 47);
        require(send(2, "full") == -11, 48);
        shared.* = stamp; // permite que B lea tras probar la cola llena
        expect(&buffer, "ack", 49);
        require(cell.* == 111, 50);
        require(send(2, "reply") == 5, 51);
        if (mode == 0) expect(&buffer, "done", 52);
        require(receive(&buffer, true) == -32, 53);
        require(send(2, "closed") == -32, 54);
        require(cell.* == 111, 55);
        output("IPC user A: OK\r\n");
        exit(21);
    }
    require(id == 2, 93);
    // Gate de prueba: si hubo IRQ antes de probar cola llena, esperar el
    // sello de A. La cola IPC propiamente dicha bloquea por eventos.
    while (shared.* == 0) {
        _ = nano_call(0, 1, 0, 0);
    }
    require(shared.* == stamp and cell.* == 222, 60);
    require(nano_call(9, 0, 64, 0) == -14, 61);
    // Three message bytes fit, but the requested 64-byte range crosses the unmapped stack top.
    // A failed receive must not consume the message (the next expect verifies FIFO).
    require(nano_call(9, 0xfffffffffe1feffc, 64, 0) == -14, 109);
    require(receive(buffer[0..1], false) == -90, 62);
    expect(&buffer, "one", 63);
    expect(&buffer, "two", 64);
    require(receive(&buffer, false) == -11, 65);
    waitTicks(); // A ha tenido oportunidad de bloquearse.
    require(nano_call(9, @intFromPtr(&buffer), buffer.len, 1) == -35, 66);
    require(send(1, "ack") == 3, 67);
    waitTicks();
    expect(&buffer, "reply", 68);
    require(cell.* == 222 and shared.* == stamp, 69);
    if (mode == 1) {
        output("IPC user B: RO fault expected\r\n");
        shared.* = 1; // permiso RO de B: Data Abort real.
        exit(70);
    }
    require(send(1, "done") == 4, 71);
    output("IPC user B: OK\r\n");
    exit(22);
}
