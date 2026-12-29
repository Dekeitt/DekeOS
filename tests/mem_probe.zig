//! Imagen de prueba para src/arch/aarch64/mem.S y fill.S: compara memset, memcpy y
//! memmove con una referencia byte a byte y vigila los bytes vecinos.
//! Cada rutina se prueba en sus condiciones de uso. mem.S, con la MMU apagada: la RAM
//! es Device y el hardware aborta cualquier acceso desalineado. QEMU 8.2 no lo emula,
//! así que boot.S activa SCTLR_EL1.A; QEMU 10 ya lo hace sin él. fill.S, que solo
//! alinea a píxel, con la MMU activa y memoria Normal.
extern fn memset(dest: [*]u8, value: c_int, len: usize) callconv(.c) [*]u8;
extern fn memcpy(dest: [*]u8, src: [*]const u8, len: usize) callconv(.c) [*]u8;
extern fn memmove(dest: [*]u8, src: [*]const u8, len: usize) callconv(.c) [*]u8;
extern fn nano_fill_rows(first: [*]u32, w: usize, h: usize, stride: usize, value: u32) callconv(.c) void;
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

/// Todos los anchos con ambos restos, 1-3 filas y las 4 alineaciones de píxel.
fn checkFill() void {
    const words: *volatile [space / 4]u32 = @ptrCast(&target);
    for (1..73) |w| for (1..4) |h| for (0..4) |offset| {
        const stride = w + 5;
        const end = 8 + offset + h * stride;
        for (0..end) |i| words[i] = 0x10000 + @as(u32, @truncate(i));
        const first = 8 + offset;
        nano_fill_rows(@as([*]u32, @ptrCast(&target)) + first, w, h, stride, 0xffa1b2c3);
        for (0..end) |i| {
            const inside = i >= first and (i - first) % stride < w and (i - first) / stride < h;
            if (words[i] != if (inside) 0xffa1b2c3 else 0x10000 + @as(u32, @truncate(i))) fail("fill", .{ w, h * 16 + offset, i });
        }
        checks += 1;
    };
}

fn sctlr() u64 {
    return asm volatile ("mrs %[out], sctlr_el1"
        : [out] "=r" (-> u64),
    );
}

const sctlr_m = 1 << 0;
const sctlr_a = 1 << 1;

/// Identidad de 4 GiB con bloques de 1 GiB: dispositivos y RAM Normal. Sin WXN, porque
/// aquí código y datos comparten bloque.
var root: [4]u64 align(64) = undefined;

/// Único sitio que retira A, y a la vez que activa la MMU: ninguna rutina puede hacer
/// accesos desalineados antes.
fn enableMmu() void {
    const block = 1 | 1 << 10; // válido y con acceso marcado
    const user_never = 1 << 54;
    root = .{
        block | user_never | 1 << 53, // Device, no ejecutable
        0x40000000 | block | user_never | 1 << 2 | 3 << 8, // Normal compartida
        0,
        0,
    };
    asm volatile (
        \\dsb sy
        \\msr mair_el1, %[mair]
        \\msr tcr_el1, %[tcr]
        \\msr ttbr0_el1, %[root]
        \\isb
        \\tlbi vmalle1
        \\dsb sy
        \\isb
        \\msr sctlr_el1, %[sctlr]
        \\isb
        :
        : [mair] "r" (@as(u64, 0xff00)),
          [tcr] "r" (@as(u64, 32 | 1 << 8 | 1 << 10 | 3 << 12 | 1 << 23)), // 4 GiB, sin TTBR1
          [root] "r" (@intFromPtr(&root)),
          [sctlr] "r" ((sctlr() | sctlr_m | 1 << 2) & ~@as(u64, sctlr_a)),
        : .{ .memory = true });
}

export fn kernel_main(level: u64) callconv(.c) noreturn {
    if (level != 1) fail("nivel", .{ level, 0, 0 });
    _ = nano_install_vectors();
    if (sctlr() & (sctlr_m | sctlr_a) != sctlr_a) fail("boot.S sin alineacion estricta", .{ sctlr(), 0, 0 });
    seed(&source, space, 91);
    checkSet();
    checkCopy();
    checkMove();
    // La memoria caché está apagada hasta aquí: no hay líneas antiguas que invalidar.
    enableMmu();
    if (sctlr() & (sctlr_m | sctlr_a) != sctlr_m) fail("MMU", .{ sctlr(), 0, 0 });
    checkFill();
    put("MEM: checks=");
    number(checks);
    // La prueba solo vale si la comprobación de alineación funciona de verdad.
    asm volatile ("msr sctlr_el1, %[value]\nisb"
        :
        : [value] "r" (sctlr() | sctlr_a),
        : .{ .memory = true });
    put("\nNANO_MEM_OK\nMEM: alignment trap ");
    _ = asm volatile ("ldr %[out], [%[address]]"
        : [out] "=r" (-> u64),
        : [address] "r" (@intFromPtr(&target) + 1),
    );
    fail("SCTLR.A sin efecto", .{ 0, 0, 0 });
}
