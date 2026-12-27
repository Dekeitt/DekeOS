//! Aplicación original de NanoOS, sin libc, enlazada como ELF64 independiente.
//! Los modos no cero son autopruebas deliberadas de protección.
extern fn nano_call(number: u64, a: u64, b: u64, c: u64) i64;
extern fn nano_jump(address: u64) noreturn;
export var process_data: u64 = 0x4e414e4f454c4639;
export var process_scratch: [8192]u8 align(4096) = [_]u8{0} ** 8192;

fn quit(status: u64) noreturn {
    _ = nano_call(2, status, 0, 0);
    while (true) {}
}

fn output(bytes: []const u8) void {
    if (nano_call(1, 1, @intFromPtr(bytes.ptr), bytes.len) != @as(i64, @intCast(bytes.len))) quit(101);
}

export fn _start(mode: u64) callconv(.c) noreturn {
    const data: *volatile u64 = &process_data;
    const scratch: *volatile [8192]u8 = &process_scratch;
    if (data.* != 0x4e414e4f454c4639) quit(102);
    for (0..8192) |i| {
        if (scratch[i] != 0) quit(103);
    }
    data.* = 1;
    // Fallos reales de acceso: nunca retornar a EL0 después de uno.
    switch (mode) {
        0 => {},
        1 => {
            const guard: *volatile u64 = @ptrFromInt(0xc01fd000);
            if (guard.* == 0) quit(104);
            quit(105);
        },
        2 => {
            const code: *volatile u32 = @ptrFromInt(@intFromPtr(&_start));
            code.* = 0;
            quit(106);
        },
        3 => nano_jump(@intFromPtr(&process_scratch)),
        4 => {
            const mmio: *volatile u32 = @ptrFromInt(0x08000004);
            if (mmio.* == 0) quit(107);
            quit(108);
        },
        else => quit(109),
    }
    if (nano_call(0, 0, 0, 0) != 1) quit(110);
    output("ELF stdout: hello\n");
    // Una sola syscall cruza dos hojas contiguas dentro de BSS.
    const msg = "ELF cross: OK\n";
    const start = 4096 - 6;
    for (msg, 0..) |byte, i| scratch[start + i] = byte;
    output(process_scratch[start..][0..msg.len]);
    if (nano_call(1, 1, 0xc01fefff, 2) != -14) quit(111);
    // Confirmar una IRQ real en EL0 usando info(ticks).
    const tick = nano_call(0, 1, 0, 0);
    if (tick < 0) quit(112);
    while (true) {
        const after = nano_call(0, 1, 0, 0);
        if (after > tick) break;
        if (after < tick) quit(113);
    }
    quit(23);
}
