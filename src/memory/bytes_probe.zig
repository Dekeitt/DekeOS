//! Prueba en el invitado de memset/memcpy/memmove (mem.S) contra un oráculo
//! por bytes: todas las alineaciones relativas y longitudes que cruzan las
//! rutas de 16, 8 y 1 byte, con bytes centinela a ambos lados.
//! Se ejecuta antes de activar la MMU, donde un acceso desalineado abortaría.
const uart = @import("../drivers/pl011.zig");

extern fn memset([*]u8, c_int, usize) [*]u8;
extern fn memcpy([*]u8, [*]const u8, usize) [*]u8;
extern fn memmove([*]u8, [*]const u8, usize) [*]u8;

const size = 256;
var src: [size]u8 align(16) = undefined;
var dst: [size]u8 align(16) = undefined;

fn pattern(i: usize) u8 {
    return @truncate(i *% 37 +% 11);
}
// Accesos volátiles: el compilador no puede convertir el oráculo en memset.
fn fill() void {
    const s: *volatile [size]u8 = &src;
    const d: *volatile [size]u8 = &dst;
    for (0..size) |i| {
        s[i] = pattern(i);
        d[i] = 0xee;
    }
}
fn at(buffer: *const [size]u8, i: usize) u8 {
    return @as(*const volatile [size]u8, buffer)[i];
}

pub fn run() !void {
    var cases: u64 = 0;
    const lengths = [_]usize{ 0, 1, 7, 8, 15, 16, 17, 31, 32, 33, 47, 63, 64, 65, 80, 127, 128, 129, 200 };
    for (0..16) |to| {
        for (lengths) |n| {
            fill();
            if (memset(dst[to..].ptr, 0x1a5, n) != dst[to..].ptr) return error.MemsetResult;
            for (0..size) |i| {
                if (at(&dst, i) != @as(u8, if (i >= to and i < to + n) 0xa5 else 0xee)) return error.Memset;
            }
            cases += 1;
            for (0..16) |from| {
                fill();
                if (memcpy(dst[to..].ptr, src[from..].ptr, n) != dst[to..].ptr) return error.MemcpyResult;
                for (0..size) |i| {
                    if (at(&dst, i) != (if (i >= to and i < to + n) pattern(i - to + from) else 0xee)) return error.Memcpy;
                }
                fill(); // solapado, en ambos sentidos
                _ = memmove(src[to..].ptr, src[from..].ptr, n);
                for (0..size) |i| {
                    if (at(&src, i) != pattern(if (i >= to and i < to + n) i - to + from else i)) return error.Memmove;
                }
                cases += 2;
            }
        }
    }
    uart.write("MEM: probe cases=");
    uart.writeDecimal(cases);
    uart.write("\nNANO_MEM_OK\n");
}
