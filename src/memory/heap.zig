//! Heap de páginas independientes, un único CPU y sin concurrencia.
//! El proveedor ofrece acquire() !usize y release(usize) !void.
//! Cada frame debe ser RW/NX, alineado a 4096 y exclusivamente del heap.
pub const page_size: usize = 4096;
pub const quantum: usize = 16;
const slots = page_size / quantum;
const words = slots / 64;
const Bitmap = [words]u64;

const Header = extern struct {
    next: usize,
    occupied: Bitmap,
    starts: Bitmap,
    live: usize,
};

pub const header_bytes = (@sizeOf(Header) + quantum - 1) & ~(quantum - 1);
const first_slot = header_bytes / quantum;
pub const max_request = page_size - header_bytes;
pub const max_alignment = page_size / 2;

comptime {
    if (@sizeOf(usize) != 8 or @sizeOf(Header) != 80)
        @compileError("Heap requiere punteros de 64 bits y cabecera de 80 bytes");
}

fn bit(n: usize) u64 {
    return @as(u64, 1) << @as(u6, @intCast(n % 64));
}

fn get(map: *const Bitmap, n: usize) bool {
    return map[n / 64] & bit(n) != 0;
}

fn set(map: *Bitmap, n: usize) void {
    map[n / 64] |= bit(n);
}

fn clear(map: *Bitmap, n: usize) void {
    map[n / 64] &= ~bit(n);
}

fn roundUp(value: usize, alignment: usize) usize {
    // Solo se llama con valores de hasta una página y potencia de dos validada.
    return (value + alignment - 1) & ~(alignment - 1);
}

fn pageHeader(base: usize) *Header {
    return @ptrFromInt(base);
}

fn findRun(header: *const Header, count: usize, step: usize) ?usize {
    var at = roundUp(first_slot, step);
    while (at + count <= slots) {
        var offset: usize = 0;
        while (offset < count and !get(&header.occupied, at + offset)) : (offset += 1) {}
        if (offset == count) return at;
        // La siguiente posición no puede incluir el bloque ocupado encontrado.
        at = roundUp(at + offset + 1, step);
    }
    return null;
}

pub const Heap = struct {
    head: usize = 0,
    pages: usize = 0,
    allocations: usize = 0,
    used_bytes: usize = 0, // Redondeado a quantum; no incluye cabecera.

    /// Los bytes devueltos no están inicializados. No usar en IRQ ni copiar
    /// un Heap vivo. Una asignación siempre cabe dentro de un único frame.
    pub fn alloc(self: *Heap, source: anytype, size: usize, alignment: usize) ![]u8 {
        if (size == 0) return error.ZeroSize;
        if (alignment == 0 or alignment > max_alignment or alignment & (alignment - 1) != 0)
            return error.InvalidAlignment;
        if (size > max_request) return error.RequestTooLarge;
        const count = roundUp(size, quantum) / quantum;
        const step = @max(alignment, quantum) / quantum;
        if (roundUp(first_slot, step) + count > slots) return error.RequestTooLarge;

        var base = self.head;
        while (base != 0) {
            const header = pageHeader(base);
            if (findRun(header, count, step)) |at|
                return self.claim(base, header, at, count, size);
            base = header.next;
        }

        base = try source.acquire();
        if (base == 0 or base % page_size != 0 or base > ~@as(usize, 0) - (page_size - 1)) {
            try source.release(base);
            return error.InvalidPage;
        }
        // El contrato del proveedor garantiza una página nueva y exclusiva.
        const header = pageHeader(base);
        header.* = .{ .next = self.head, .occupied = [_]u64{0} ** words, .starts = [_]u64{0} ** words, .live = 0 };
        self.head = base;
        self.pages += 1;
        return self.claim(base, header, roundUp(first_slot, step), count, size);
    }

    fn claim(self: *Heap, base: usize, header: *Header, at: usize, count: usize, size: usize) []u8 {
        for (at..at + count) |n| set(&header.occupied, n);
        set(&header.starts, at);
        header.live += 1;
        self.allocations += 1;
        self.used_bytes += count * quantum;
        const ptr: [*]u8 = @ptrFromInt(base + at * quantum);
        return ptr[0..size];
    }

    /// Solo admite el puntero inicial de un objeto vivo de este Heap.
    /// No toca páginas ajenas ni dereferencia el puntero suministrado.
    pub fn free(self: *Heap, source: anytype, ptr: [*]u8) !void {
        const address = @intFromPtr(ptr);
        const wanted = address & ~(page_size - 1);
        if (address % quantum != 0) return error.InvalidPointer;
        const at = (address - wanted) / quantum;
        if (at < first_slot) return error.InvalidPointer;

        var link = &self.head;
        while (link.* != 0) {
            const base = link.*;
            const header = pageHeader(base);
            if (base != wanted) {
                link = &header.next;
                continue;
            }

            if (!get(&header.starts, at)) return error.InvalidPointer;
            if (!get(&header.occupied, at) or header.live == 0) return error.CorruptHeap;
            var end = at + 1;
            // Una nueva asignación adyacente delimita la anterior.
            while (end < slots and get(&header.occupied, end) and !get(&header.starts, end)) : (end += 1) {}
            const bytes = (end - at) * quantum;
            if (self.used_bytes < bytes or self.allocations == 0 or self.pages == 0)
                return error.CorruptHeap;
            if (header.live == 1) {
                // Si falla release no se altera estado alguno. Tras éxito
                // no volver a tocar la cabecera: el PMM posee ya la página.
                const next = header.next;
                try source.release(base);
                link.* = next;
                self.pages -= 1;
            } else {
                for (at..end) |n| clear(&header.occupied, n);
                clear(&header.starts, at);
                header.live -= 1;
            }
            self.allocations -= 1;
            self.used_bytes -= bytes;
            return;
        }
        return error.InvalidPointer;
    }
};

// Proveedor de host: entrega marcos separados por un marco de separación,
// sin recurrir al allocator de std ni requerir contigüidad de las páginas.
const Fake = struct {
    backing: [8][page_size]u8 align(page_size) = undefined,
    occupied: [4]bool = [_]bool{false} ** 4,
    limit: usize = 4,
    fail_release: bool = false,
    count: usize = 0,

    pub fn acquire(self: *Fake) !usize {
        for (0..self.limit) |i| {
            if (self.occupied[i]) continue;
            self.occupied[i] = true;
            self.count += 1;
            return @intFromPtr(&self.backing[2 * i]);
        }
        return error.OutOfMemory;
    }

    pub fn release(self: *Fake, base: usize) !void {
        if (self.fail_release) return error.ReleaseFailed;
        for (0..self.limit) |i| {
            if (base != @intFromPtr(&self.backing[2 * i])) continue;
            if (!self.occupied[i]) return error.DoubleRelease;
            self.occupied[i] = false;
            self.count -= 1;
            return;
        }
        return error.ForeignPage;
    }
};

test "tamaños mixtos, alineación y recuperación sin dañar vecinos" {
    const t = @import("std").testing;
    var heap: Heap = .{};
    var source: Fake = .{};
    const a = try heap.alloc(&source, 31, 16);
    const b = try heap.alloc(&source, 128, 64);
    const c = try heap.alloc(&source, 513, 32);
    try t.expectEqual(@as(usize, 1), heap.pages);
    try t.expectEqual(@as(usize, 688), heap.used_bytes);
    try t.expectEqual(@as(usize, 0), @intFromPtr(b.ptr) % 64);
    try t.expectEqual(@as(usize, 0), @intFromPtr(c.ptr) % 32);
    @memset(a, 0xa5);
    @memset(b, 0xb6);
    @memset(c, 0xc7);
    try heap.free(&source, b.ptr);
    const d = try heap.alloc(&source, 128, 64);
    try t.expectEqual(@intFromPtr(b.ptr), @intFromPtr(d.ptr));
    @memset(d, 0x77);
    for (a) |value| try t.expectEqual(@as(u8, 0xa5), value);
    for (c) |value| try t.expectEqual(@as(u8, 0xc7), value);
    try heap.free(&source, a.ptr);
    try heap.free(&source, c.ptr);
    try heap.free(&source, d.ptr);
    try t.expectEqual(Heap{}, heap);
    try t.expectEqual(@as(usize, 0), source.count);
}

test "huecos adyacentes se reutilizan sin lista de bloques libres" {
    const t = @import("std").testing;
    var heap: Heap = .{};
    var source: Fake = .{ .limit = 1 };
    const a = try heap.alloc(&source, 1024, 16);
    const b = try heap.alloc(&source, 1024, 16);
    const c = try heap.alloc(&source, 1024, 16);
    try t.expectError(error.OutOfMemory, heap.alloc(&source, 1024, 16));
    try heap.free(&source, a.ptr);
    // Dos huecos no adyacentes todavía no caben en un bloque de 1500 bytes.
    try t.expectError(error.OutOfMemory, heap.alloc(&source, 1500, 16));
    try heap.free(&source, b.ptr);
    const large = try heap.alloc(&source, 2048, 16);
    try t.expectEqual(@intFromPtr(a.ptr), @intFromPtr(large.ptr));
    try heap.free(&source, large.ptr);
    try heap.free(&source, c.ptr);
    try t.expectEqual(Heap{}, heap);
}

test "límites y alineaciones no provocan overflow ni consumen páginas" {
    const t = @import("std").testing;
    var heap: Heap = .{};
    var source: Fake = .{};
    try t.expectError(error.ZeroSize, heap.alloc(&source, 0, 16));
    try t.expectError(error.InvalidAlignment, heap.alloc(&source, 8, 0));
    try t.expectError(error.InvalidAlignment, heap.alloc(&source, 8, 3));
    try t.expectError(error.InvalidAlignment, heap.alloc(&source, 8, 4096));
    try t.expectError(error.RequestTooLarge, heap.alloc(&source, ~@as(usize, 0), 16));
    try t.expectError(error.RequestTooLarge, heap.alloc(&source, max_request, 32));
    try t.expectEqual(@as(usize, 0), source.count);
    const a = try heap.alloc(&source, max_request, quantum);
    const b = try heap.alloc(&source, 2048, max_alignment);
    try t.expectEqual(@as(usize, 2), heap.pages);
    try t.expectEqual(@as(usize, 0), @intFromPtr(b.ptr) % max_alignment);
    @memset(a, 42);
    @memset(b, 99);
    try heap.free(&source, a.ptr);
    try heap.free(&source, b.ptr);
    try t.expectEqual(Heap{}, heap);
}

test "punteros interiores, cabeceras, memoria ajena y doble liberación" {
    const t = @import("std").testing;
    var source: Fake = .{};
    var a: Heap = .{};
    var b: Heap = .{};
    const x = try a.alloc(&source, 64, 16);
    const y = try a.alloc(&source, 32, 16);
    const z = try b.alloc(&source, 32, 16);
    const header: [*]u8 = @ptrFromInt(@intFromPtr(x.ptr) & ~(page_size - 1));
    try t.expectError(error.InvalidPointer, a.free(&source, header));
    try t.expectError(error.InvalidPointer, a.free(&source, x.ptr + 1));
    try t.expectError(error.InvalidPointer, a.free(&source, x.ptr + 16));
    try t.expectError(error.InvalidPointer, a.free(&source, z.ptr));
    try t.expectError(error.InvalidPointer, b.free(&source, x.ptr));
    try a.free(&source, x.ptr);
    try t.expectError(error.InvalidPointer, a.free(&source, x.ptr));
    try a.free(&source, y.ptr);
    try t.expectError(error.InvalidPointer, a.free(&source, y.ptr));
    try b.free(&source, z.ptr);
    try t.expectEqual(Heap{}, a);
    try t.expectEqual(Heap{}, b);
    try t.expectEqual(@as(usize, 0), source.count);
}

test "agotamiento de proveedor, páginas no contiguas y lista intermedia" {
    const t = @import("std").testing;
    var source: Fake = .{ .limit = 3 };
    var heap: Heap = .{};
    const a = try heap.alloc(&source, max_request, quantum);
    const b = try heap.alloc(&source, max_request, quantum);
    const c = try heap.alloc(&source, max_request, quantum);
    try t.expectEqual(@as(usize, 3), heap.pages);
    try t.expect(@intFromPtr(b.ptr) - @intFromPtr(a.ptr) == 2 * page_size);
    const before = heap;
    try t.expectError(error.OutOfMemory, heap.alloc(&source, 1, 1));
    try t.expectEqual(before, heap);
    try heap.free(&source, b.ptr);
    const d = try heap.alloc(&source, max_request, quantum);
    try t.expectEqual(@intFromPtr(b.ptr), @intFromPtr(d.ptr));
    try heap.free(&source, a.ptr);
    try heap.free(&source, d.ptr);
    try heap.free(&source, c.ptr);
    try t.expectEqual(Heap{}, heap);
    try t.expectEqual(@as(usize, 0), source.count);
}

test "fallo de devolución preserva objeto, lista y contadores" {
    const t = @import("std").testing;
    var source: Fake = .{};
    var heap: Heap = .{};
    const a = try heap.alloc(&source, 7, 1);
    @memset(a, 0xab);
    const before = heap;
    source.fail_release = true;
    try t.expectError(error.ReleaseFailed, heap.free(&source, a.ptr));
    try t.expectEqual(before, heap);
    for (a) |value| try t.expectEqual(@as(u8, 0xab), value);
    source.fail_release = false;
    try heap.free(&source, a.ptr);
    try t.expectEqual(Heap{}, heap);
}

test "secuencia determinista de asignaciones y liberaciones" {
    const t = @import("std").testing;
    var source: Fake = .{};
    var heap: Heap = .{};
    var objects: [24]?[]u8 = [_]?[]u8{null} ** 24;
    var random: u32 = 0x1234abcd;
    for (0..600) |_| {
        random = random *% 1664525 +% 1013904223;
        const i: usize = @intCast((random >> 8) % objects.len);
        if (objects[i]) |obj| {
            for (obj) |value| try t.expectEqual(@as(u8, @intCast(i + 1)), value);
            try heap.free(&source, obj.ptr);
            objects[i] = null;
        } else {
            const size = @as(usize, (random >> 16) % 500) + 1;
            const alignment = @as(usize, 1) << @as(u6, @intCast((random >> 4) % 8));
            const obj = heap.alloc(&source, size, alignment) catch |err| {
                if (err != error.OutOfMemory) return err;
                continue;
            };
            try t.expectEqual(@as(usize, 0), @intFromPtr(obj.ptr) % alignment);
            @memset(obj, @intCast(i + 1));
            objects[i] = obj;
        }
    }
    for (objects, 0..) |maybe_obj, i| {
        if (maybe_obj) |obj| {
            for (obj) |value| try t.expectEqual(@as(u8, @intCast(i + 1)), value);
            try heap.free(&source, obj.ptr);
        }
    }
    try t.expectEqual(Heap{}, heap);
    try t.expectEqual(@as(usize, 0), source.count);
}
