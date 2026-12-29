//! Rutinas del kernel cronometradas en una CPU ARM64 real, como proceso de Linux.
//!
//! Se compila igual que el kernel (Cortex-A53 sin SIMD, ReleaseSmall, los mismos
//! .S) y solo usa Linux para escribir y salir. Mide código que no toca hardware:
//! nada de excepciones, MMU, TLB, dispositivos ni planificación. Eso exige KVM o
//! una placa: `benchmarks/kvm_profile.py`.
const std = @import("std");
const abi = @import("graphics/desktop_abi.zig");
const raster = @import("graphics/raster.zig");
const frame = @import("graphics/frame.zig");
const zero_page = @import("memory/zero_page.zig");
const editor = @import("editor");
const options = @import("bench_options");

extern fn nano_fill_rows(first: [*]u32, w: usize, h: usize, stride: usize, value: u32) callconv(.c) void;

fn linux(call: u64, a: u64, b: u64, c: u64) u64 {
    return asm volatile ("svc #0"
        : [ret] "={x0}" (-> u64),
        : [call] "{x8}" (call),
          [a] "{x0}" (a),
          [b] "{x1}" (b),
          [c] "{x2}" (c),
        : .{ .memory = true });
}
fn print(comptime format: []const u8, args: anytype) void {
    var buffer: [256]u8 = undefined;
    const line = std.fmt.bufPrint(&buffer, format, args) catch unreachable;
    if (linux(64, 1, @intFromPtr(line.ptr), line.len) != line.len) linuxExit(2);
}
fn linuxExit(status: u64) noreturn {
    _ = linux(94, status, 0, 0);
    unreachable;
}
pub const panic = std.debug.FullPanic(struct {
    fn call(message: []const u8, _: ?usize) noreturn {
        _ = linux(64, 2, @intFromPtr(message.ptr), message.len);
        linuxExit(3);
    }
}.call);
fn counter() u64 {
    return asm volatile ("isb\n mrs %[t], cntvct_el0\n isb"
        : [t] "=r" (-> u64),
    );
}
fn frequency() u64 {
    return asm volatile ("mrs %[t], cntfrq_el0"
        : [t] "=r" (-> u64),
    );
}

const samples = 41;
/// Repite hasta que cada muestra dura 1 ms o más y da mínimo y mediana en ps.
fn measure(name: []const u8, comptime work: fn () void) void {
    const hz = frequency();
    var rounds: u64 = 1;
    while (true) : (rounds *= 2) {
        const start = counter();
        for (0..rounds) |_| work();
        if ((counter() - start) * 1000 >= hz) break;
    }
    var times: [samples]u64 = undefined;
    for (&times) |*time| {
        const start = counter();
        for (0..rounds) |_| work();
        time.* = @intCast(@as(u128, counter() - start) * 1_000_000_000_000 / hz / rounds);
    }
    std.sort.insertion(u64, &times, {}, std.sort.asc(u64));
    print("NATIVE {s} min_ps={d} median_ps={d} rounds={d}\n", .{ name, times[0], times[samples / 2], rounds });
}
/// El compilador no puede suponer nada sobre la memoria que ve la rutina medida.
fn clobber(pointer: anytype) void {
    asm volatile (""
        :
        : [p] "r" (pointer),
        : .{ .memory = true });
}

var page: [2][4096]u8 align(4096) = undefined;
fn copy(comptime len: usize) fn () void {
    return struct {
        fn work() void {
            var n: usize = len; // longitud en ejecución, como en el kernel
            clobber(&n);
            @memcpy(page[1][0..n], page[0][0..n]);
            clobber(&page);
        }
    }.work;
}
fn clearPage() void {
    @memset(&page[1], 0);
    clobber(&page);
}
fn checkPage() void {
    clobber(&page);
    if (!zero_page.isZero(&page[1])) unreachable;
}

var memory: frame.Memory align(4096) = undefined;
var whole: [abi.width * abi.height]u32 align(4096) = undefined;
fn fillAssembly() void {
    nano_fill_rows(&whole, abi.width, frame.strip_rows, abi.width, 0x152334);
    clobber(&whole);
}
fn fillLoop() void {
    for (whole[0 .. abi.width * frame.strip_rows]) |*pixel| {
        pixel.* = 0x152334;
        asm volatile (""); // ReleaseSmall llamaría a la rutina en ensamblador
    }
    clobber(&whole);
}

/// Un escritorio lleno: fondo, tres ventanas y catorce líneas de 24 letras.
var screen: frame.Frame = .{ .memory = &memory };
fn box(x: u16, y: u16, w: u16, h: u16, color: u32) void {
    const room = screen.reserve(1).?;
    room[0] = .{ .x = x, .y = y, .w = w, .h = h, .color = color };
    if (!screen.commit(1)) unreachable;
}
fn text(x: u16, y: u16, chars: []const u8, scale: u8) void {
    const count = 1 + abi.slots(chars.len);
    const room = screen.reserve(count).?;
    room[0] = .{ .x = x, .y = y, .w = @as(u16, @intCast(chars.len)) * 6 * scale - scale, .h = @as(u16, 7) * scale, .color = 0xf3f6fa, .text = .{ .len = @intCast(chars.len), .scale = scale } };
    const tail = std.mem.sliceAsBytes(room[1..]);
    @memset(tail, 0);
    @memcpy(tail[0..chars.len], chars);
    if (!screen.commit(count)) unreachable;
}
fn compose() void {
    box(0, 0, abi.width, abi.height, 0x0b1725);
    box(0, 0, abi.width, 24, 0x203248);
    text(8, 5, "NANOOS", 2);
    for ([_][4]u16{ .{ 8, 32, 159, 198 }, .{ 177, 32, 135, 94 }, .{ 177, 136, 135, 94 } }) |w| {
        box(w[0], w[1], w[2], w[3], 0x445568);
        box(w[0] + 1, w[1] + 1, w[2] - 2, w[3] - 2, 0x152334);
        box(w[0] + 1, w[1] + 1, w[2] - 2, 22, 0x33465a);
        text(w[0] + 8, w[1] + 5, "WINDOW", 2);
        for (0..if (w[3] > 100) 14 else 2) |row| text(w[0] + 8, w[1] + 27 + @as(u16, @intCast(row)) * 11, "THE QUICK BROWN FOX JUMP"[0..if (w[3] > 100) 24 else 20], 1);
    }
}
fn paintStrips() void {
    var strips = frame.Strips{ .rest = .{ .x = 0, .y = 0, .w = abi.width, .h = abi.height } };
    while (strips.next()) |strip| screen.paint(strip);
    clobber(&memory);
}
fn paintWhole() void {
    var surface = raster.Surface.init(&whole, abi.width, abi.height, abi.width) catch unreachable;
    var orders = abi.Orders{ .batch = memory.slots[0..screen.count] };
    while (orders.next()) |order| order.paint(&surface);
    clobber(&whole);
}

var note: [4000]u8 = undefined;
var state: editor.Editor = .{ .data = &note };
var grid: editor.protocol.Page = undefined;
var out: editor.protocol.Outbox(editor.protocol.Page) = undefined;
/// Letra y retroceso al final de una nota larga, con sus mensajes.
fn typeLetter() void {
    for ([_]u16{ 30, 14 }) |key| {
        state.edit(key);
        grid.clear();
        state.view(&grid);
        while (true) {
            var message: editor.protocol.Message = undefined;
            out.next(&grid, &message);
            clobber(&message);
            if (message.more == 0) break;
        }
    }
}

fn verify() void {
    // Las dos formas de pintar deben coincidir antes de comparar su tiempo.
    paintWhole();
    var strips = frame.Strips{ .rest = .{ .x = 0, .y = 0, .w = abi.width, .h = abi.height } };
    while (strips.next()) |strip| {
        screen.paint(strip);
        const pixels = strip.h * abi.width;
        if (!std.mem.eql(u32, memory.pixels[0..pixels], whole[strip.y * abi.width ..][0..pixels])) {
            print("NATIVE ERROR strips differ\n", .{});
            linuxExit(4);
        }
    }
}
export fn nano_native_main() callconv(.c) noreturn {
    @memset(&page[0], 0x5a);
    compose();
    verify();
    print("NATIVE BEGIN mem_asm={} hz={d} slots={d}\n", .{ options.mem_asm, frequency(), screen.count });
    measure("page-clear-4096", clearPage);
    measure("page-check-zero-4096", checkPage);
    measure("copy-64", copy(64));
    measure("copy-512", copy(512));
    measure("copy-4096", copy(4096));
    measure("fill-strip-asm", fillAssembly);
    measure("fill-strip-loop", fillLoop);
    measure("desktop-strips", paintStrips);
    measure("desktop-whole", paintWhole);
    for (&note, 0..) |*c, i| c.* = if (i % 31 == 30) '\n' else 'A';
    state.loaded(3990) catch unreachable;
    out = .{ .shown = undefined };
    out.shown.clear();
    measure("editor-two-keys", typeLetter);
    print("NATIVE OK\n", .{});
    linuxExit(0);
}
comptime {
    // El kernel de Linux entrega sp alineado; no hace falta nada más.
    asm (
        \\.global _start
        \\_start: bl nano_native_main
    );
}
