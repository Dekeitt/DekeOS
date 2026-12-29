//! Plan de acceso a memoria EL0, sin desreferenciar ninguna direccion.
const std = @import("std");
const abi = @import("abi.zig");

pub const page_size: u64 = 4096;
pub const va_limit: u64 = 1 << 32;
pub const pa_limit: u64 = 1 << 32;
pub const Access = enum { rx, ro, rw, none };
pub const Page = struct {
    va: u64,
    pa: u64,
    access: Access,
};
/// Tramo dentro de una página. Referencia la ventana en vez de copiarla: un Plan
/// cabe en 40 bytes y devolverlo no cuesta un memcpy en cada syscall.
pub const Chunk = struct {
    page: *const Page,
    index: u8, // posición de page en la ventana
    offset: u16,
    len: u16,
};
pub const Plan = struct {
    chunks: [2]Chunk = undefined, // max_write < page_size: a lo sumo dos hojas
    count: usize = 0,
};

comptime {
    if (abi.max_write > page_size) @compileError("plan necesita mas de dos hojas");
}

pub const Direction = enum { from_user, to_user };

pub fn plan(pages: []const Page, address: u64, length: usize) !Plan {
    return planAccess(pages, address, length, .from_user);
}

pub fn planAccess(pages: []const Page, address: u64, length: usize, direction: Direction) !Plan {
    var result: Plan = undefined;
    try planInto(&result, pages, address, length, direction);
    return result;
}

/// Escribe en el Plan del llamador: devolverlo por valor lo copiaría.
pub fn planInto(result: *Plan, pages: []const Page, address: u64, length: usize, direction: Direction) !void {
    result.count = 0;
    if (length == 0) return;
    if (length > abi.max_write or address == 0 or address >= va_limit) return error.InvalidRange;
    const end = @addWithOverflow(address, @as(u64, @intCast(length)));
    if (end[1] != 0 or end[0] > va_limit) return error.InvalidRange;
    var cursor = address;
    while (cursor < end[0]) {
        const base = cursor & ~(page_size - 1);
        var selected: ?usize = null;
        for (pages, 0..) |*page, i| {
            if (page.va == base) {
                if (selected != null) return error.AmbiguousPage;
                selected = i;
            }
        }
        const index = selected orelse return error.NotUserPage;
        const page = &pages[index];
        if (page.access == .none or page.pa == 0 or page.pa >= pa_limit or page.pa % page_size != 0)
            return error.NotUserPage;
        if (direction == .to_user and page.access != .rw) return error.NotWritable;
        const offset = cursor - base;
        const count: u64 = @min(end[0] - cursor, page_size - offset);
        if (result.count >= result.chunks.len) return error.InvalidRange;
        result.chunks[result.count] = .{ .page = page, .index = @intCast(index), .offset = @intCast(offset), .len = @intCast(count) };
        result.count += 1;
        cursor += count;
    }
}

const example_pages = [_]Page{
    .{ .va = 0xc0000000, .pa = 0x40108000, .access = .rx },
    .{ .va = 0xc0002000, .pa = 0x40203000, .access = .rw },
    .{ .va = 0xc0004000, .pa = 0x40209000, .access = .rw },
};

test "codigo, datos, pila y limite de pagina exacto" {
    const t = std.testing;
    for (example_pages) |page| {
        const p = try plan(&example_pages, page.va + 4095, 1);
        try t.expectEqual(@as(usize, 1), p.count);
        try t.expectEqual(page.pa, p.chunks[0].page.pa);
        try t.expectEqual(@as(usize, 4095), p.chunks[0].offset);
        try t.expectEqual(@as(usize, 1), p.chunks[0].len);
        const entire = try plan(&example_pages, page.va + 128, abi.max_write);
        try t.expectEqual(@as(usize, abi.max_write), entire.chunks[0].len);
    }
    try t.expectEqual(@as(usize, 0), (try plan(&example_pages, std.math.maxInt(u64), 0)).count);
}

test "huecos, alias fisicos, kernel, MMIO y overflow" {
    const t = std.testing;
    for ([_]u64{ 0, 0xc0001000, 0xc0003000, 0xc0005000, 0x40108000, 0x40203000, 0x08000004 }) |address|
        try t.expectError(if (address == 0) error.InvalidRange else error.NotUserPage, plan(&example_pages, address, 1));
    try t.expectError(error.NotUserPage, plan(&example_pages, 0xc0000fff, 2));
    try t.expectError(error.NotUserPage, plan(&example_pages, 0xc0002fff, 2));
    try t.expectError(error.InvalidRange, plan(&example_pages, std.math.maxInt(u64) - 1, 4));
    try t.expectError(error.InvalidRange, plan(&example_pages, va_limit - 1, 2));
    try t.expectError(error.InvalidRange, plan(&example_pages, va_limit, 1));
    try t.expectError(error.InvalidRange, plan(&example_pages, 0xc0002000, abi.max_write + 1));
}

test "dos paginas virtuales contiguas con PA dispersas; acceso denegado y duplicado" {
    const t = std.testing;
    var adjacent = [_]Page{
        .{ .va = 0x1000, .pa = 0x8000, .access = .rw },
        .{ .va = 0x2000, .pa = 0x3000, .access = .rx },
    };
    const p = try plan(&adjacent, 0x1ffe, 4);
    try t.expectEqual(@as(usize, 2), p.count);
    try t.expectEqual(@as(usize, 2), p.chunks[0].len);
    try t.expectEqual(@as(usize, 2), p.chunks[1].len);
    try t.expectEqual(@as(u64, 0x3000), p.chunks[1].page.pa);
    for (p.chunks[0..p.count]) |chunk| try t.expectEqual(chunk.page.pa, adjacent[chunk.index].pa);
    adjacent[1].access = .none;
    try t.expectError(error.NotUserPage, plan(&adjacent, 0x1ffe, 4));
    adjacent[1].va = 0x1000;
    try t.expectError(error.AmbiguousPage, plan(&adjacent, 0x1000, 1));
}

test "copy_to_user: dos páginas RW, rechazo previo de segunda RO/RX o hueco" {
    const t = std.testing;
    var adjacent = [_]Page{
        .{ .va = 0x1000, .pa = 0x8000, .access = .rw },
        .{ .va = 0x2000, .pa = 0x3000, .access = .rw },
    };
    const full = try planAccess(&adjacent, 0x1ffe, 4, .to_user);
    try t.expectEqual(@as(usize, 2), full.count);
    adjacent[1].access = .ro;
    try t.expectError(error.NotWritable, planAccess(&adjacent, 0x1ffe, 4, .to_user));
    try t.expectEqual(@as(usize, 2), (try planAccess(&adjacent, 0x1ffe, 4, .from_user)).count);
    adjacent[1].access = .rx;
    try t.expectError(error.NotWritable, planAccess(&adjacent, 0x1ffe, 4, .to_user));
    try t.expectError(error.NotUserPage, planAccess(adjacent[0..1], 0x1ffe, 4, .to_user));
    try t.expectEqual(@as(usize, 0), (try planAccess(&adjacent, 0, 0, .to_user)).count);
}
