//! Imagen de prueba para src/arch/aarch64/mem.S: compara memset, memcpy y
//! memmove con una referencia byte a byte, vigila los bytes vecinos y activa
//! SCTLR_EL1.A. Con la MMU apagada el hardware aborta cualquier acceso
//! desalineado y QEMU 8.2 no lo emula; con A=1 QEMU sí genera la excepción.
extern fn memset(dest: [*]u8, value: c_int, len: usize) callconv(.c) [*]u8;
extern fn memcpy(dest: [*]u8, src: [*]const u8, len: usize) callconv(.c) [*]u8;
extern fn memmove(dest: [*]u8, src: [*]const u8, len: usize) callconv(.c) [*]u8;
extern fn nano_install_vectors() callconv(.c) u64;

const guard = 64; // más que el mayor paso de las rutinas fuera de su bucle
const space = 1024;
var target: [space]u8 align(16) = undefined;
var source: [space]u8 align(16) = undefined;
var checks: u64 = 0;

fn put(text: []const u8) void {
    const data: *volatile u32 = @ptrFromInt(0x09000000);
    const flags: *const volatile u32 = @ptrFromInt(0x09000018);
    for (text) |byte| {
        while (flags.* & 0x20 != 0) {}
        data.* = byte;
    }
}

fn number(value: u64) void {
    var digits: [20]u8 = undefined;
    var at: usize = digits.len;
    var rest = value;
    while (true) {
        at -= 1;
        digits[at] = '0' + @as(u8, @intCast(rest % 10));
        rest /= 10;
        if (rest == 0) break;
    }
    put(digits[at..]);
}

fn fail(name: []const u8, values: [3]u64) noreturn {
    put("MEM ERROR: ");
    put(name);
    for (values) |value| {
        put(" ");
        number(value);
    }
    put("\n");
    while (true) asm volatile ("wfe");
}

export fn nano_handle_exception(frame: *const [102]u64) callconv(.c) noreturn {
    fail("excepcion slot/esr/elr", .{ frame[31], frame[34], frame[32] });
}

fn pattern(i: usize) u8 {
    return @truncate(i *% 167 +% (i >> 3) +% 13);
}

/// Referencia con accesos volátiles: el compilador no puede cambiarla por la
/// propia rutina que se está probando.
fn seed(buffer: *[space]u8, end: usize, add: u8) void {
    const bytes: *volatile [space]u8 = buffer;
    for (0..end) |i| bytes[i] = pattern(i) +% add;
}

fn sizes(i: usize) ?usize {
    if (i <= 208) return i; // un bloque grande, su resto y otro más
    const extra = [_]usize{ 255, 256, 257, 383, 384, 511, 512, 640, 777 };
    return if (i - 209 < extra.len) extra[i - 209] else null;
}

fn checkSet() void {
    var i: usize = 0;
    while (sizes(i)) |len| : (i += 1) for (0..16) |offset| {
        const end = guard + offset + len + guard;
        seed(&target, end, 0);
        const dest = target[guard + offset ..].ptr;
        // Solo cuentan los 8 bits bajos del valor.
        if (memset(dest, 0x1a5, len) != dest) fail("memset retorno", .{ len, offset, 0 });
        const bytes: *volatile [space]u8 = &target;
        for (0..end) |at| {
            const inside = at >= guard + offset and at < guard + offset + len;
            if (bytes[at] != if (inside) 0xa5 else pattern(at)) fail("memset", .{ len, offset, at });
        }
        checks += 1;
    };
}

fn checkCopy() void {
    var i: usize = 0;
    while (sizes(i)) |len| : (i += 1) for (0..16) |to| for (0..16) |from| {
        const end = guard + to + len + guard;
        seed(&target, end, 0);
        const dest = target[guard + to ..].ptr;
        if (memcpy(dest, source[guard + from ..].ptr, len) != dest) fail("memcpy retorno", .{ len, to, from });
        const bytes: *volatile [space]u8 = &target;
        for (0..end) |at| {
            const inside = at >= guard + to and at < guard + to + len;
            const wanted = if (inside) pattern(at - to + from) +% 91 else pattern(at);
            if (bytes[at] != wanted) fail("memcpy", .{ len, to * 16 + from, at });
        }
        checks += 1;
    };
}

fn checkMove() void {
    var i: usize = 0;
    while (sizes(i)) |len| : (i += 1) for (0..16) |from| {
        // Solapes hacia atrás y hacia delante, incluidos distancia 0 y bloques.
        for ([_]isize{ -64, -48, -33, -32, -17, -16, -9, -8, -7, -4, -1, 0, 1, 4, 7, 8, 9, 16, 17, 32, 33, 48, 64 }) |distance| {
            const start = 2 * guard + from;
            const to: usize = @intCast(@as(isize, @intCast(start)) + distance);
            const end = @max(start, to) + len + guard;
            seed(&target, end, 0);
            const dest = target[to..].ptr;
            if (memmove(dest, target[start..].ptr, len) != dest) fail("memmove retorno", .{ len, from, to });
            const bytes: *volatile [space]u8 = &target;
            for (0..end) |at| {
                const inside = at >= to and at < to + len;
                if (bytes[at] != if (inside) pattern(at - to + start) else pattern(at)) fail("memmove", .{ len, start, to });
            }
            checks += 1;
        }
    };
}

export fn kernel_main(level: u64) callconv(.c) noreturn {
    if (level != 1) fail("nivel", .{ level, 0, 0 });
    _ = nano_install_vectors();
    asm volatile (
        \\mrs x9, sctlr_el1
        \\orr x9, x9, #2
        \\msr sctlr_el1, x9
        \\isb
        ::: .{ .x9 = true });
    seed(&source, space, 91);
    checkSet();
    checkCopy();
    checkMove();
    put("MEM: checks=");
    number(checks);
    // La prueba solo vale si la comprobación de alineación está activa de verdad.
    put("\nNANO_MEM_OK\nMEM: alignment trap ");
    _ = asm volatile ("ldr %[out], [%[address]]"
        : [out] "=r" (-> u64),
        : [address] "r" (@intFromPtr(&target) + 1),
    );
    fail("SCTLR.A sin efecto", .{ 0, 0, 0 });
}
