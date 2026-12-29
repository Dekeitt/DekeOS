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

const rd: u64 = 1;
const wr: u64 = 2;
const create: u64 = 4;
const trunc: u64 = 8;

fn expect(actual: i64, wanted: i64, failure: u64) void {
    if (actual != wanted) quit(failure);
}
fn openFile(path: []const u8, flags: u64) i64 {
    return nano_call(3, @intFromPtr(path.ptr), path.len, flags);
}
fn readFile(fd: u64, buffer: []u8) i64 {
    return nano_call(5, fd, @intFromPtr(buffer.ptr), buffer.len);
}
fn writeFile(fd: u64, bytes: []const u8) i64 {
    return nano_call(1, fd, @intFromPtr(bytes.ptr), bytes.len);
}
fn closeFile(fd: u64) i64 {
    return nano_call(4, fd, 0, 0);
}
fn equals(bytes: []const u8, wanted: []const u8) bool {
    if (bytes.len != wanted.len) return false;
    const ptr: [*]const volatile u8 = bytes.ptr;
    for (wanted, 0..) |byte, i| {
        if (ptr[i] != byte) return false;
    }
    return true;
}

fn files(sequence: u64) void {
    const greeting: []const u8 = "NanoOS RAM disk\n";
    const note: []const u8 = "Nano file\n";
    const scratch: *volatile [8192]u8 = &process_scratch;
    const cross = process_scratch[4096-6 ..][0..32];
    const stack_end: *const volatile u8 = @ptrFromInt(0xfffffffffe1fefff);

    // FD del proceso anterior no es válido. Rutas/fronteras/flags.
    expect(readFile(3, cross), -9, 120);
    expect(openFile("/missing", rd), -2, 121);
    expect(openFile("/a/b", rd), -22, 122);
    expect(openFile("/", rd), -21, 123);
    expect(openFile("/welcome.txt", rd | (1 << 40)), -22, 124);
    expect(nano_call(3, 0, 1, rd), -14, 125);
    expect(nano_call(3, 0, 33, rd), -36, 126);
    expect(nano_call(3, 0xfffffffffe1fefff, 2, wr | create), -14, 127);
    expect(openFile("/welcome.txt", wr), -13, 128);

    expect(openFile("/welcome.txt", rd), 3, 129);
    expect(writeFile(3, "bad"), -9, 130);
    expect(nano_call(5, 3, @intFromPtr(&_start), 1), -14, 131);
    expect(nano_call(5, 3, @intFromPtr(greeting.ptr), 1), -14, 132);
    expect(nano_call(5, 3, 0x40100000, 1), -14, 133);
    expect(nano_call(5, 3, 0x08000004, 1), -14, 134);
    const before = stack_end.*;
    expect(nano_call(5, 3, 0xfffffffffe1fefff, 2), -14, 135);
    if (stack_end.* != before) quit(136);
    expect(nano_call(5, 3, 0xFFFFFFFFFFFFFFFE, 4), -14, 137);
    expect(nano_call(5, 3, 0, 257), -90, 138);
    expect(nano_call(5, 3, 0, 0), 0, 139);
    for (0..cross.len) |i| scratch[4096-6+i] = 0xa5;
    expect(readFile(3, cross), @intCast(greeting.len), 140);
    if (!equals(cross[0..greeting.len], greeting)) quit(141);
    for (greeting.len..cross.len) |i| {
        if (scratch[4096-6+i] != 0xa5) quit(142);
    }
    // EOF no toca puntero.
    expect(nano_call(5, 3, 0, 16), 0, 143);
    expect(closeFile(3), 0, 144);
    expect(closeFile(3), -9, 145);

    // La segunda instancia ve datos de la primera, no sus descriptores.
    if (sequence == 0) {
        expect(openFile("/note.txt", rd), -2, 146);
    } else {
        expect(openFile("/note.txt", rd), 3, 147);
        expect(readFile(3, cross), @intCast(note.len), 148);
        if (!equals(cross[0..note.len], note)) quit(149);
        expect(closeFile(3), 0, 150);
    }
    expect(openFile("/note.txt", rd | wr | create | trunc), 3, 151);
    expect(writeFile(3, "Nano"), 4, 152);
    expect(nano_call(1, 3, 0xfffffffffe1fefff, 2), -14, 153);
    expect(nano_call(1, 3, 0, 257), -90, 154);
    expect(writeFile(3, " file\n"), 6, 155);
    expect(closeFile(3), 0, 156);
    expect(openFile("/note.txt", rd), 3, 157);
    expect(readFile(3, cross[0..note.len-1]), @intCast(note.len-1), 158);
    if (!equals(cross[0..note.len-1], note[0..note.len-1])) quit(159);
    // Aunque quede 1 byte, la petición de 2 cruza la guardia y debe fallar.
    expect(nano_call(5, 3, 0xfffffffffe1fefff, 2), -14, 160);
    expect(readFile(3, cross[0..1]), 1, 161);
    if (!equals(cross[0..1], "\n")) quit(162);
    expect(readFile(3, cross), 0, 163);
    expect(closeFile(3), 0, 164);

    // Agotamiento de descriptores; números completos de 64 bits.
    for (3..7) |fd| expect(openFile("/welcome.txt", rd), @intCast(fd), 165);
    expect(openFile("/welcome.txt", rd), -24, 166);
    expect(nano_call(5, (1 << 32) + 3, @intFromPtr(&cross[0]), 1), -9, 167);
    for (3..7) |fd| expect(closeFile(fd), 0, 168);

    // Capacidad por fichero: dos bloques, fallo atómico, lectura exacta.
    expect(openFile("/full.bin", wr | create | trunc), 3, 169);
    for (0..256) |i| scratch[i] = 0x5a;
    const block = process_scratch[0..256];
    expect(writeFile(3, block), 256, 170);
    expect(writeFile(3, block), 256, 171);
    expect(writeFile(3, "x"), -28, 172);
    expect(closeFile(3), 0, 173);
    expect(openFile("/full.bin", rd), 3, 174);
    for (0..2) |_| {
        for (0..256) |i| scratch[i] = 0;
        expect(readFile(3, block), 256, 175);
        for (0..256) |i| {
            if (scratch[i] != 0x5a) quit(176);
        }
    }
    expect(readFile(3, block), 0, 177);
    expect(closeFile(3), 0, 178);
    expect(openFile("/spare", wr | create), 3, 179);
    expect(closeFile(3), 0, 180);
    expect(openFile("/overflow", wr | create), -28, 181);

    // Dejar dos handles a propósito: el reaper debe cerrarlos.
    expect(openFile("/note.txt", rd), 3, 182);
    expect(openFile("/welcome.txt", rd), 4, 183);
    output("VFS user: OK\n");
}

export fn _start(mode: u64, sequence: u64) callconv(.c) noreturn {
    const data: *volatile u64 = &process_data;
    const scratch: *volatile [8192]u8 = &process_scratch;
    if (data.* != 0x4e414e4f454c4639) quit(102);
    for (0..8192) |i| {
        if (scratch[i] != 0) quit(103);
    }
    data.* = 1;
    // Cada aborto debe liberar un descriptor real que quedó abierto.
    if (mode != 0) {
        expect(readFile(3, process_scratch[0..1]), -9, 114);
        expect(openFile("/welcome.txt", rd), 3, 115);
    }
    // Fallos reales de acceso: nunca retornar a EL0 después de uno.
    switch (mode) {
        0 => {},
        1 => {
            const guard: *volatile u64 = @ptrFromInt(0xfffffffffe1fd000);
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
    if (nano_call(1, 1, 0xfffffffffe1fefff, 2) != -14) quit(111);
    files(sequence);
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
