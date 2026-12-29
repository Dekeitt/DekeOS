//! Parser ELF64 estricto, independiente de MMU y memoria física.
const std = @import("std");

pub const page_size: u64 = 4096;
pub const image_base: u64 = 0xffff_ffff_fe00_0000;
pub const stack_va: u64 = image_base + 0x1fe000;
pub const stack_top: u64 = stack_va + page_size;
pub const guard_va: u64 = stack_va - page_size;
/// Pila que queda siempre, como mínimo, cuando los datos comparten su página.
pub const min_stack = 3 * 1024;
pub const max_pages = 16;
pub const max_segments = 8;
pub const max_file = 128 * 1024;
pub const Kind = enum { rx, ro, rw };
pub const Segment = struct {
    va: u64,
    offset: usize,
    filesz: usize,
    memsz: usize,
    kind: Kind,
};
pub const Page = struct { va: u64, kind: Kind };
pub const Plan = struct {
    entry: u64,
    segments: [max_segments]Segment = undefined,
    segment_count: usize = 0,
    pages: [max_pages]Page = undefined,
    page_count: usize = 0,
    sp: u64 = stack_top, // más abajo si hay datos en la página de pila
};

/// Campos con su alineación natural: la imagen empieza alineada a 8 y phoff es
/// múltiplo de 8 (parse() comprueba ambas cosas antes de leer).
fn read(comptime T: type, bytes: []const u8, offset: usize) T {
    const field: *const T = @ptrCast(@alignCast(bytes[offset..][0..@sizeOf(T)]));
    return std.mem.littleToNative(T, field.*);
}

fn add(a: u64, b: u64) !u64 {
    const sum = @addWithOverflow(a, b);
    if (sum[1] != 0) return error.Overflow;
    return sum[0];
}

/// Subconjunto intencional: ET_EXEC, AArch64, LE, PT_LOAD con VA alineada
/// a 4 KiB, sin intérprete, segmentos dinámicos ni páginas solapadas.
/// El offset solo debe cumplir p_align (potencia de dos entre 16 y 4096),
/// congruente con la VA; ver inPlace() para los que no se copian.
/// Un único segmento RW puede ir al final de la página de pila, por encima del SP
/// inicial: la pila crece alejándose de él y sigue topando con la guardia.
pub fn parse(bytes: []const u8) !Plan {
    if (bytes.len < 64 or bytes.len > max_file) return error.InvalidFileSize;
    if (@intFromPtr(bytes.ptr) % 8 != 0) return error.Unaligned;
    // 7F 'E' 'L' 'F', clase 64, little-endian, versión 1; el octavo es el OSABI.
    if (read(u64, bytes, 0) & 0x00ff_ffff_ffff_ffff != 0x0001_0102_464c_457f or
        read(u16, bytes, 16) != 2 or read(u16, bytes, 18) != 183 or read(u32, bytes, 20) != 1 or
        read(u32, bytes, 48) != 0 or read(u16, bytes, 52) != 64 or read(u16, bytes, 54) != 56)
        return error.InvalidHeader;
    const phoff = read(u64, bytes, 32);
    const phnum = read(u16, bytes, 56);
    if (phnum == 0 or phnum > max_segments or phoff < 64 or phoff % 8 != 0)
        return error.InvalidProgramHeaders;
    const phend = try add(phoff, @as(u64, phnum) * 56);
    if (phend > bytes.len) return error.Truncated;
    var plan: Plan = .{ .entry = read(u64, bytes, 24) };
    var entry_valid = false;
    for (0..phnum) |i| {
        const off: usize = @intCast(phoff + i * 56);
        const ph = bytes[off..][0..56];
        const typ = read(u32, ph, 0);
        if (typ == 0) continue; // PT_NULL
        if (typ != 1) return error.UnsupportedSegment;
        const kind: Kind = switch (read(u32, ph, 4)) {
            5 => .rx,
            4 => .ro,
            6 => .rw,
            else => return error.InvalidPermissions,
        };
        const file_off = read(u64, ph, 8);
        const va = read(u64, ph, 16);
        const filesz = read(u64, ph, 32);
        const memsz = read(u64, ph, 40);
        const alignment = read(u64, ph, 48);
        if (alignment < 16 or alignment > page_size or !std.math.isPowerOfTwo(alignment) or
            file_off % alignment != 0 or va < image_base or memsz == 0 or filesz > memsz)
            return error.InvalidSegment;
        const beside_stack = kind == .rw and va >= stack_va + min_stack;
        const limit = if (beside_stack) stack_top else guard_va;
        if (va >= limit or va & ((if (beside_stack) alignment else page_size) - 1) != 0) return error.InvalidSegment;
        const file_end = try add(file_off, filesz);
        // Un segmento de solo lectura puede empezar en la cabecera; uno de datos, no.
        const with_header = file_off == 0 and kind != .rw;
        if (file_end > bytes.len or (filesz != 0 and file_off < phend and !with_header)) return error.Truncated;
        const end = try add(va, memsz);
        if (end > limit) return error.InvalidSegment;
        var page = va;
        if (beside_stack) {
            if (plan.sp != stack_top) return error.OverlappingPages;
            plan.sp = va;
            page = end;
        }
        while (page < end) : (page += page_size) {
            if (plan.page_count == max_pages) return error.TooManyPages;
            for (plan.pages[0..plan.page_count]) |old| {
                if (old.va == page) return error.OverlappingPages;
            }
            plan.pages[plan.page_count] = .{ .va = page, .kind = kind };
            plan.page_count += 1;
        }
        // p_paddr deliberadamente no se usa: el PMM decide marcos.
        plan.segments[plan.segment_count] = .{ .va = va, .offset = @intCast(file_off), .filesz = @intCast(filesz), .memsz = @intCast(memsz), .kind = kind };
        plan.segment_count += 1;
        if (kind == .rx and plan.entry % 4 == 0 and plan.entry >= va and
            filesz >= 4 and plan.entry - va <= filesz - 4 and
            plan.entry - va + file_off >= phend) entry_valid = true;
    }
    if (!entry_valid) return error.InvalidEntry;
    return plan;
}

/// ¿Se puede mapear el segmento desde la propia imagen? Solo lectura, sin BSS y en
/// páginas que pertenecen enteras a la imagen: EL0 ve hasta el final de la última.
pub fn inPlace(bytes: []const u8, segment: Segment) bool {
    return segment.kind != .rw and segment.filesz == segment.memsz and
        (@intFromPtr(bytes.ptr) | bytes.len | segment.offset) % page_size == 0;
}

fn put(comptime T: type, bytes: []u8, offset: usize, value: T) void {
    std.mem.writeInt(T, bytes[offset..][0..@sizeOf(T)], value, .little);
}

fn fixture() [8196]u8 {
    var bytes = [_]u8{0} ** 8196;
    @memcpy(bytes[0..7], "\x7fELF\x02\x01\x01");
    put(u16, &bytes, 16, 2);
    put(u16, &bytes, 18, 183);
    put(u32, &bytes, 20, 1);
    put(u64, &bytes, 24, image_base);
    put(u64, &bytes, 32, 64);
    put(u16, &bytes, 52, 64);
    put(u16, &bytes, 54, 56);
    put(u16, &bytes, 56, 2);
    put(u32, &bytes, 64, 1);
    put(u32, &bytes, 68, 5);
    put(u64, &bytes, 72, 4096);
    put(u64, &bytes, 80, image_base);
    put(u64, &bytes, 96, 4);
    put(u64, &bytes, 104, 8);
    put(u64, &bytes, 112, 4096);
    put(u32, &bytes, 120, 1);
    put(u32, &bytes, 124, 6);
    put(u64, &bytes, 128, 8192);
    put(u64, &bytes, 136, image_base + 8192);
    put(u64, &bytes, 152, 4);
    put(u64, &bytes, 160, 4097);
    put(u64, &bytes, 168, 4096);
    return bytes;
}

test "ELF válido, BSS multipágina, páginas dispersas y sin usar p_paddr" {
    const t = std.testing;
    var bytes align(8) = fixture();
    put(u64, &bytes, 88, 0x09000000); // p_paddr malicioso se ignora
    const plan = try parse(&bytes);
    try t.expectEqual(image_base, plan.entry);
    try t.expectEqual(@as(usize, 2), plan.segment_count);
    try t.expectEqual(@as(usize, 3), plan.page_count);
    try t.expectEqual(Kind.rx, plan.pages[0].kind);
    try t.expectEqual(image_base + 12288, plan.pages[2].va);
    try t.expectEqual(@as(usize, 4097), plan.segments[1].memsz);
}

test "ELF truncado, clase, máquina, tipo, tamaños, desbordamiento de PHDR" {
    const t = std.testing;
    var bytes align(8) = fixture();
    try t.expectError(error.InvalidFileSize, parse(bytes[0..63]));
    try t.expectError(error.Truncated, parse(bytes[0..100]));
    try t.expectError(error.Truncated, parse(bytes[0..8194]));
    bytes[4] = 1;
    try t.expectError(error.InvalidHeader, parse(&bytes));
    bytes = fixture();
    put(u16, &bytes, 18, 62);
    try t.expectError(error.InvalidHeader, parse(&bytes));
    bytes = fixture();
    put(u16, &bytes, 16, 3);
    try t.expectError(error.InvalidHeader, parse(&bytes));
    bytes = fixture();
    put(u64, &bytes, 32, std.math.maxInt(u64) - 7);
    try t.expectError(error.Overflow, parse(&bytes));
}

test "ELF W^X, intérprete/dinámico, solapamiento, guardia, tamaños y entry" {
    const t = std.testing;
    var bytes align(8) = fixture();
    put(u32, &bytes, 68, 7);
    try t.expectError(error.InvalidPermissions, parse(&bytes));
    bytes = fixture();
    put(u32, &bytes, 120, 3);
    try t.expectError(error.UnsupportedSegment, parse(&bytes));
    bytes = fixture();
    put(u32, &bytes, 120, 2);
    try t.expectError(error.UnsupportedSegment, parse(&bytes));
    bytes = fixture();
    put(u64, &bytes, 136, image_base);
    try t.expectError(error.OverlappingPages, parse(&bytes));
    bytes = fixture();
    put(u64, &bytes, 136, guard_va);
    try t.expectError(error.InvalidSegment, parse(&bytes));
    bytes = fixture();
    put(u64, &bytes, 160, std.math.maxInt(u64));
    try t.expectError(error.Overflow, parse(&bytes));
    bytes = fixture();
    put(u64, &bytes, 160, 3);
    try t.expectError(error.InvalidSegment, parse(&bytes));
    bytes = fixture();
    put(u64, &bytes, 160, page_size * max_pages);
    try t.expectError(error.TooManyPages, parse(&bytes));
    bytes = fixture();
    put(u64, &bytes, 24, image_base + 4);
    try t.expectError(error.InvalidEntry, parse(&bytes));
    put(u64, &bytes, 24, image_base + 8192);
    try t.expectError(error.InvalidEntry, parse(&bytes));
    put(u64, &bytes, 24, image_base + 1);
    try t.expectError(error.InvalidEntry, parse(&bytes));
}

test "ELF compacto: p_align entre 16 y 4096, offset congruente" {
    const t = std.testing;
    var bytes align(8) = fixture();
    put(u64, &bytes, 168, 16);
    put(u64, &bytes, 128, 4096 + 16); // offset no alineado a página
    const plan = try parse(&bytes);
    try t.expectEqual(@as(usize, 4096 + 16), plan.segments[1].offset);
    try t.expectEqual(image_base + 8192, plan.segments[1].va);
    put(u64, &bytes, 128, 4096 + 8);
    try t.expectError(error.InvalidSegment, parse(&bytes));
    put(u64, &bytes, 128, 4096 + 16);
    for ([_]u64{ 0, 1, 8, 24, 8192, 1 << 63 }) |bad| {
        put(u64, &bytes, 168, bad);
        try t.expectError(error.InvalidSegment, parse(&bytes));
    }
    // La VA sigue exigiendo página completa: es lo que protege W^X.
    put(u64, &bytes, 168, 16);
    put(u64, &bytes, 136, image_base + 8192 + 16);
    try t.expectError(error.InvalidSegment, parse(&bytes));
}

test "ELF con datos en la página de pila: encima del SP, sin tocar la guardia" {
    const t = std.testing;
    var bytes align(8) = fixture();
    put(u64, &bytes, 160, 64);
    put(u64, &bytes, 168, 16);
    try t.expectEqual(stack_top, (try parse(&bytes)).sp);
    for ([_]u64{ stack_top - 64, stack_top - 128, stack_va + min_stack }) |va| {
        put(u64, &bytes, 136, va);
        const plan = try parse(&bytes);
        try t.expectEqual(va, plan.sp); // alineado a 16 por serlo a p_align
        try t.expectEqual(@as(usize, 1), plan.page_count); // la pila ya se reserva siempre
        try t.expectEqual(va, plan.segments[1].va);
    }
    // Pila insuficiente, desalineado, más allá de la página y en la guardia.
    for ([_]u64{ stack_va, stack_va + 16, stack_va + min_stack - 16, stack_top - 72, stack_top - 48, stack_top, stack_top + 16, guard_va, guard_va + 64 }) |va| {
        put(u64, &bytes, 136, va);
        try t.expectError(error.InvalidSegment, parse(&bytes));
    }
    // Solo datos: ni código ni constantes en una página escribible.
    put(u64, &bytes, 136, stack_top - 64);
    put(u32, &bytes, 124, 4);
    try t.expectError(error.InvalidSegment, parse(&bytes));
    put(u32, &bytes, 124, 5);
    try t.expectError(error.InvalidSegment, parse(&bytes));
    // Y solo uno, aunque no se solapen.
    put(u32, &bytes, 124, 6);
    put(u16, &bytes, 56, 3);
    @memcpy(bytes[176..232], bytes[120..176]);
    put(u64, &bytes, 176 + 16, stack_top - 128);
    try t.expectError(error.OverlappingPages, parse(&bytes));
}

test "ELF en su sitio: cabecera dentro de RX, nunca datos, y páginas enteras" {
    const t = std.testing;
    var bytes align(4096) = fixture() ++ [_]u8{0} ** (3 * 4096 - 8196);
    // RX desde el principio del archivo, con la entrada detrás de las cabeceras.
    put(u64, &bytes, 72, 0);
    put(u64, &bytes, 96, 200);
    put(u64, &bytes, 104, 200);
    put(u64, &bytes, 24, image_base + 176);
    const plan = try parse(&bytes);
    try t.expect(inPlace(&bytes, plan.segments[0]));
    try t.expect(!inPlace(&bytes, plan.segments[1])); // RW
    try t.expect(!inPlace(bytes[0..8200], plan.segments[0])); // última página ajena
    try t.expect(!inPlace(bytes[4096 - 8 ..][0..4096], plan.segments[0]));
    var other = plan.segments[0];
    other.memsz += 1;
    try t.expect(!inPlace(&bytes, other));
    other = plan.segments[0];
    other.offset = 16;
    try t.expect(!inPlace(&bytes, other));
    other = plan.segments[0];
    other.kind = .rw; // ni aunque cumpla lo demás
    try t.expect(!inPlace(&bytes, other));
    // La entrada no puede caer en la cabecera, ni un segmento RW incluirla.
    put(u64, &bytes, 24, image_base + 172);
    try t.expectError(error.InvalidEntry, parse(&bytes));
    put(u64, &bytes, 24, image_base + 176);
    put(u64, &bytes, 128, 0);
    try t.expectError(error.Truncated, parse(&bytes));
    put(u64, &bytes, 128, 8192);
    put(u64, &bytes, 72, 16); // a mitad de cabecera
    put(u64, &bytes, 112, 16);
    try t.expectError(error.Truncated, parse(&bytes));
}
