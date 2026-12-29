//! Asignador de páginas físicas de 4 KiB, sin heap ni MMU.
const ranges = @import("region.zig");
const Range = ranges.Range;
pub const page_size: u64 = 4096;
pub const max_pages = 64 * 1024 * 1024 / page_size;
const max_words = max_pages / 64;
const Region = struct { base: u64, count: usize, first: usize };
pub const State = enum { outside, reserved, free, allocated };

pub const Allocator = struct {
    regions: [ranges.max_ram_regions]Region,
    region_count: usize,
    total_pages: usize,
    reserved_pages: usize,
    free_pages: usize,
    hint: usize,
    used: [max_words]u64,
    reserved: [max_words]u64,

    pub fn init(self: *Allocator, ram: []const Range, reservations: []const Range) !void {
        self.region_count = 0;
        self.total_pages = 0;
        self.reserved_pages = 0;
        self.free_pages = 0;
        self.hint = 0;
        if (ram.len > self.regions.len) return error.TooManyRegions;
        for (ram) |r| {
            const end = try r.end();
            const top = end - end % page_size;
            const extra = (page_size - r.start % page_size) % page_size;
            if (extra >= r.size) continue;
            const base = r.start + extra;
            if (top <= base) continue;
            const count = (top - base) / page_size;
            if (count > max_pages - self.total_pages) return error.CapacityExceeded;
            self.regions[self.region_count] = .{ .base = base, .count = @intCast(count), .first = 0 };
            self.region_count += 1;
            self.total_pages += @intCast(count);
        }
        if (self.total_pages == 0) return error.NoMemory;
        // Ordenar solo los descriptores de intervalos, no las páginas.
        var i: usize = 1;
        while (i < self.region_count) : (i += 1) {
            const item = self.regions[i];
            var j = i;
            while (j > 0 and self.regions[j - 1].base > item.base) : (j -= 1)
                self.regions[j] = self.regions[j - 1];
            self.regions[j] = item;
        }
        var first: usize = 0;
        var previous_end: u64 = 0;
        for (self.regions[0..self.region_count]) |*r| {
            if (r.base < previous_end) return error.OverlappingMemory;
            previous_end = r.base + @as(u64, r.count) * page_size;
            r.first = first;
            first += r.count;
        }
        self.free_pages = self.total_pages;
        @memset(&self.used, ~@as(u64, 0));
        @memset(&self.reserved, ~@as(u64, 0));
        for (0..self.wordCount()) |word| {
            const remaining = self.total_pages - word * 64;
            const invalid: u64 = if (remaining >= 64) 0 else
                ~((@as(u64, 1) << @as(u6, @intCast(remaining))) - 1);
            self.used[word] = invalid;
            self.reserved[word] = invalid;
        }
        for (reservations) |r| try self.reserve(r);
    }

    /// Solo arranque directo: tras consumir el DTB, guardar una página y el
    /// kernel, sin retirar reservas reales del firmware ni consumir sus slots.
    /// No hay operación general de "desreservar" en tiempo de ejecución.
    pub fn initBoot(self: *Allocator, map: *const ranges.MemoryMap, base: u64, kernel: Range, reclaim: bool) !void {
        const end = try kernel.end();
        if ((base | kernel.start | end) % page_size != 0 or kernel.start <= base or kernel.size == 0)
            return error.InvalidKernelBounds;
        const boot = Range{ .start = base, .size = end - base };
        if (!map.contains(boot)) return error.BootOutsideRAM;
        for (map.reservedRanges()) |r| {
            const top = try r.end();
            if (r.start < end and top > kernel.start) return error.KernelOverlapsReservation;
        }
        try self.init(map.ramRanges(), map.reservedRanges());
        try self.reserve(.{ .start = base, .size = if (reclaim) page_size else boot.size });
        if (reclaim) try self.reserve(kernel);
    }

    fn reserve(self: *Allocator, r: Range) !void {
        const end = try r.end();
        if (r.size == 0) return;
        for (self.regions[0..self.region_count]) |reg| {
            const top = reg.base + @as(u64, reg.count) * page_size;
            const start = @max(r.start, reg.base);
            const stop = @min(end, top);
            if (start >= stop) continue;
            const lo = reg.first + (start - reg.base) / page_size;
            const hi = reg.first + (stop - reg.base - 1) / page_size + 1;
            for (lo..hi) |index| {
                const mask = bit(index);
                const word = index / 64;
                if (self.reserved[word] & mask != 0) continue;
                self.reserved[word] |= mask;
                self.used[word] |= mask;
                self.reserved_pages += 1;
                self.free_pages -= 1;
            }
        }
    }

    fn bit(index: usize) u64 {
        return @as(u64, 1) << @as(u6, @intCast(index % 64));
    }

    fn wordCount(self: *const Allocator) usize {
        return (self.total_pages + 63) / 64;
    }

    pub fn bitmapBytes(self: *const Allocator) usize {
        return self.wordCount() * 2 * @sizeOf(u64);
    }

    pub fn storageBytes() usize {
        return max_words * 2 * @sizeOf(u64);
    }

    pub fn indexOf(self: *const Allocator, addr: u64) ?usize {
        if (addr % page_size != 0) return null;
        for (self.regions[0..self.region_count]) |r| {
            if (addr < r.base) break;
            const offset = (addr - r.base) / page_size;
            if (offset < r.count) return r.first + @as(usize, @intCast(offset));
        }
        return null;
    }

    pub fn addressAt(self: *const Allocator, index: usize) ?u64 {
        for (self.regions[0..self.region_count]) |r| {
            if (index >= r.first and index - r.first < r.count)
                return r.base + @as(u64, @intCast(index - r.first)) * page_size;
        }
        return null;
    }

    pub fn state(self: *const Allocator, addr: u64) State {
        const index = self.indexOf(addr) orelse return .outside;
        const mask = bit(index);
        if (self.reserved[index / 64] & mask != 0) return .reserved;
        return if (self.used[index / 64] & mask != 0) .allocated else .free;
    }

    pub const Uniform = struct { base: u64, count: usize, reserved: bool };

    /// Mayor tramo desde `index`, de hasta `limit` páginas y sin salir de su
    /// región, cuyas páginas comparten el estado reservada/no reservada.
    pub fn uniformRun(self: *const Allocator, index: usize, limit: usize) ?Uniform {
        const reg = for (self.regions[0..self.region_count]) |r| {
            if (index >= r.first and index - r.first < r.count) break r;
        } else return null;
        const max = @min(limit, reg.count - (index - reg.first));
        const reserved = self.reserved[index / 64] & bit(index) != 0;
        var count: usize = 0;
        while (count < max) {
            const at = index + count;
            const word = self.reserved[at / 64];
            // Bits a uno donde el estado cambia; los desplazados entran a cero.
            const change = (if (reserved) ~word else word) >> @as(u6, @intCast(at % 64));
            if (change != 0) {
                count += @ctz(change);
                break;
            }
            count += 64 - at % 64;
        }
        return .{ .base = reg.base + @as(u64, index - reg.first) * page_size, .count = @min(count, max), .reserved = reserved };
    }

    /// ¿El tramo lógico describe RAM físicamente contigua, no reservada?
    /// Incluye páginas asignadas (p. ej. las propias tablas de la MMU).
    /// Los índices están ordenados por PA, sin duplicados, y los sucesivos
    /// distan al menos una página. Si los extremos coinciden, no hay huecos.
    /// El backend de referencia conserva el recorrido H23; contar consultas
    /// solo en builds de benchmark (sin estado persistente).
    pub fn unreservedRun(self: *const Allocator, first: usize, base: u64, count: usize,
        comptime by_word: bool, comptime measure: bool, checks: *usize) bool
    {
        if (count == 0 or first >= self.total_pages or count > self.total_pages - first or base % page_size != 0)
            return false;
        const last = @addWithOverflow(base, @as(u64, count - 1) * page_size);
        if (last[1] != 0) return false;
        if (by_word) {
            if (self.addressAt(first) != base or self.addressAt(first + count - 1) != last[0])
                return false;
            var index = first;
            const end = first + count;
            while (index < end) {
                const offset: u6 = @intCast(index % 64);
                const length = @min(end - index, 64 - @as(usize, offset));
                const mask = if (length == 64) ~@as(u64, 0) else
                    ((@as(u64, 1) << @as(u6, @intCast(length))) - 1) << offset;
                if (measure) checks.* += 1;
                if (self.reserved[index / 64] & mask != 0) return false;
                index += length;
            }
        } else {
            for (0..count) |offset| {
                const addr = base + @as(u64, offset) * page_size;
                if (measure) checks.* += 1;
                if (self.addressAt(first + offset) != addr or self.state(addr) == .reserved)
                    return false;
            }
        }
        return true;
    }

    /// Solo desde un contexto serializado; con multitarea, IRQ enmascaradas.
    pub fn allocate(self: *Allocator) ?u64 {
        if (self.free_pages == 0) return null;
        while (self.hint < self.wordCount()) : (self.hint += 1) {
            const free_bits = ~self.used[self.hint];
            if (free_bits == 0) continue;
            const offset: usize = @ctz(free_bits);
            const index = self.hint * 64 + offset;
            const addr = self.addressAt(index) orelse return null;
            self.used[self.hint] |= bit(index);
            self.free_pages -= 1;
            return addr;
        }
        return null;
    }

    /// Reserva transaccional de un tramo físicamente contiguo en una región.
    /// No usa la pista como límite: un tramo puede comenzar antes de ella.
    pub fn allocateRun(self: *Allocator, count: usize) ?u64 {
        if (count == 0 or count > self.free_pages) return null;
        for (self.regions[0..self.region_count]) |reg| {
            if (reg.count < count) continue;
            var length: usize = 0;
            for (reg.first..reg.first + reg.count) |index| {
                if (self.used[index / 64] & bit(index) != 0) {
                    length = 0;
                    continue;
                }
                length += 1;
                if (length == count) {
                    const first = index + 1 - count;
                    for (first..index + 1) |i| self.used[i / 64] |= bit(i);
                    self.free_pages -= count;
                    return reg.base + @as(u64, first - reg.first) * page_size;
                }
            }
        }
        return null;
    }

    /// Libera un tramo del mismo dominio físico después de validar todas las
    /// páginas. El propietario debe conservar base y longitud correctas.
    pub fn freeRun(self: *Allocator, addr: u64, count: usize) !void {
        if (count == 0 or count > self.total_pages) return error.InvalidRun;
        if (addr % page_size != 0) return error.Unaligned;
        const first = self.indexOf(addr) orelse return error.OutsideMemory;
        var in_region = false;
        for (self.regions[0..self.region_count]) |reg| {
            if (first >= reg.first and first - reg.first < reg.count) {
                in_region = count <= reg.count - (first - reg.first);
                break;
            }
        }
        if (!in_region) return error.InvalidRun;
        for (first..first + count) |i| {
            if (self.reserved[i / 64] & bit(i) != 0) return error.ReservedPage;
            if (self.used[i / 64] & bit(i) == 0) return error.DoubleFree;
        }
        for (first..first + count) |i| self.used[i / 64] &= ~bit(i);
        self.free_pages += count;
        self.hint = @min(self.hint, first / 64);
    }

    pub fn free(self: *Allocator, addr: u64) !void {
        if (addr % page_size != 0) return error.Unaligned;
        const index = self.indexOf(addr) orelse return error.OutsideMemory;
        const word = index / 64;
        const mask = bit(index);
        if (self.reserved[word] & mask != 0) return error.ReservedPage;
        if (self.used[word] & mask == 0) return error.DoubleFree;
        self.used[word] &= ~mask;
        self.free_pages += 1;
        self.hint = @min(self.hint, word);
    }
};

test "regiones dispersas, reserva parcial superpuesta y agotamiento" {
    const t = @import("std").testing;
    var a: Allocator = undefined;
    try a.init(&.{
        .{ .start = 0x100000, .size = 5 * page_size },
        .{ .start = 0x1000, .size = 70 * page_size },
    }, &.{
        .{ .start = 0x1fff, .size = 2 },
        .{ .start = 0x2000, .size = page_size },
    });
    try t.expectEqual(@as(usize, 75), a.total_pages);
    try t.expectEqual(@as(usize, 2), a.reserved_pages);
    try t.expectEqual(@as(usize, 73), a.free_pages);
    try t.expectEqual(@as(usize, 32), a.bitmapBytes());
    try t.expectEqual(State.outside, a.state(0x80000));
    try t.expectError(error.ReservedPage, a.free(0x1000));
    try t.expectError(error.Unaligned, a.free(0x3001));
    try t.expectError(error.OutsideMemory, a.free(0x80000));
    var last: u64 = 0;
    for (0..73) |_| {
        const addr = a.allocate() orelse return error.EarlyExhaustion;
        try t.expect(addr > last);
        try t.expectEqual(State.allocated, a.state(addr));
        last = addr;
    }
    try t.expectEqual(@as(u64, 0x104000), last);
    try t.expect(a.allocate() == null);
    try a.free(0x3000);
    try t.expectError(error.DoubleFree, a.free(0x3000));
    try t.expectEqual(@as(?u64, 0x3000), a.allocate());
    try t.expect(a.allocate() == null);
}

test "alineación hacia dentro, límites y desbordamiento" {
    const t = @import("std").testing;
    var a: Allocator = undefined;
    try a.init(&.{.{ .start = 1, .size = 3 * page_size - 2 }}, &.{});
    try t.expectEqual(@as(usize, 1), a.total_pages);
    try t.expectEqual(@as(?u64, page_size), a.allocate());
    try t.expect(a.allocate() == null);
    try t.expectError(error.AddressOverflow, a.init(&.{.{ .start = ~@as(u64, 0), .size = 2 }}, &.{}));
    try t.expectError(error.CapacityExceeded, a.init(&.{.{ .start = 0, .size = (max_pages + 1) * page_size }}, &.{}));
    try t.expectError(error.OverlappingMemory, a.init(&.{
        .{ .start = 0x1000, .size = 2 * page_size },
        .{ .start = 0x2000, .size = page_size },
    }, &.{}));
}


test "tramos contiguos: huecos, regiones separadas, rollback y reuso" {
    const t = @import("std").testing;
    var a: Allocator = undefined;
    try a.init(&.{
        .{ .start = 0x1000, .size = 4 * page_size },
        .{ .start = 0x9000, .size = 3 * page_size },
    }, &.{.{ .start = 0x2000, .size = page_size }});
    try t.expectEqual(@as(?u64, null), a.allocateRun(4));
    try t.expectEqual(@as(?u64, null), a.allocateRun(0));
    try t.expectEqual(@as(usize, 6), a.free_pages);
    try t.expectEqual(@as(?u64, 0x3000), a.allocateRun(2));
    try t.expectEqual(@as(?u64, 0x9000), a.allocateRun(3));
    try t.expectEqual(@as(usize, 1), a.free_pages);
    try t.expectError(error.ReservedPage, a.freeRun(0x2000, 3));
    try t.expectError(error.InvalidRun, a.freeRun(0x4000, 2));
    try t.expectEqual(State.allocated, a.state(0x3000));
    try a.free(0x3000);
    try t.expectError(error.DoubleFree, a.freeRun(0x3000, 2));
    try t.expectEqual(State.allocated, a.state(0x4000));
    try a.free(0x4000);
    try a.freeRun(0x9000, 3);
    try t.expectEqual(@as(usize, 6), a.free_pages);
    try t.expectEqual(@as(?u64, 0x3000), a.allocateRun(2));
    try a.freeRun(0x3000, 2);
    try t.expectEqual(@as(?u64, 0x1000), a.allocate());
}

test "tramo atraviesa palabra de bitmap sin atravesar región" {
    const t = @import("std").testing;
    var a: Allocator = undefined;
    try a.init(&.{.{ .start = 0x1000, .size = 70 * page_size }},
        &.{.{ .start = 0x1000, .size = 63 * page_size }});
    const addr = 64 * page_size;
    try t.expectEqual(@as(?u64, addr), a.allocateRun(4));
    try t.expectEqual(@as(usize, 3), a.free_pages);
    try a.freeRun(addr, 4);
    try t.expectEqual(@as(usize, 7), a.free_pages);
    try t.expectEqual(@as(?u64, addr), a.allocate());
}

test "arranque: hueco reclamable, reservas parciales y adyacentes, guarda y kernel" {
    const t = @import("std").testing;
    const base: u64 = 0x40000000;
    const kernel = Range{ .start = base + 8 * page_size, .size = 2 * page_size };
    var map: ranges.MemoryMap = .{};
    try map.addRam(.{ .start = base, .size = 16 * page_size });
    // Un rango cruza dos páginas; el último byte del hueco también se reserva.
    try map.addReserved(.{ .start = base + 2 * page_size - 1, .size = 2 });
    try map.addReserved(.{ .start = kernel.start - 1, .size = 1 });
    try map.addReserved(.{ .start = base + 12 * page_size, .size = 1 });
    var a: Allocator = undefined;
    try a.initBoot(&map, base, kernel, false);
    try t.expectEqual(@as(usize, 5), a.free_pages);
    try a.initBoot(&map, base, kernel, true);
    try t.expectEqual(@as(usize, 9), a.free_pages);
    for ([_]usize{ 0, 1, 2, 7, 8, 9, 12 }) |i| {
        try t.expectEqual(State.reserved, a.state(base + i * page_size));
        try t.expectError(error.ReservedPage, a.free(base + i * page_size));
    }
    try t.expectEqual(@as(?u64, base + 3 * page_size), a.allocateRun(4));
    try a.freeRun(base + 3 * page_size, 4);
    for ([_]usize{ 3, 4, 5, 6, 10, 11, 13, 14, 15 }) |i|
        try t.expectEqual(@as(?u64, base + i * page_size), a.allocate());
    try t.expect(a.allocate() == null);
}

test "arranque: sin hueco util, mapa lleno, errores sin liberar reservas" {
    const t = @import("std").testing;
    const base: u64 = 0x40000000;
    const kernel = Range{ .start = base + 2 * page_size, .size = page_size };
    var map: ranges.MemoryMap = .{};
    var a: Allocator = undefined;
    try t.expectError(error.BootOutsideRAM, a.initBoot(&map, base, kernel, true));
    try map.addRam(.{ .start = base, .size = 4 * page_size });
    // Todos los slots reales ocupados; la reserva del kernel no usa otro.
    for (0..ranges.max_reserved_regions) |_| try map.addReserved(.{ .start = base + page_size, .size = 1 });
    try a.initBoot(&map, base, kernel, true);
    try t.expectEqual(@as(usize, 1), a.free_pages);
    try t.expectEqual(@as(?u64, base + 3 * page_size), a.allocate());
    try t.expect(a.allocate() == null);
    map.reserved[0] = .{ .start = kernel.start - 1, .size = 2 };
    try t.expectError(error.KernelOverlapsReservation, a.initBoot(&map, base, kernel, true));
    try t.expectError(error.InvalidKernelBounds, a.initBoot(&map, base + 1, kernel, true));
    try t.expectError(error.InvalidKernelBounds, a.initBoot(&map, base, .{ .start = base, .size = page_size }, true));
    try t.expectError(error.AddressOverflow, a.initBoot(&map, base, .{ .start = ~@as(u64, 0), .size = 2 }, true));
}


test "tramo uniforme: contra consulta página a página, regiones y palabras" {
    const t = @import("std").testing;
    var a: Allocator = undefined;
    try a.init(&.{
        .{ .start = 0x100000, .size = 200 * page_size },
        .{ .start = 0x1000, .size = 70 * page_size },
    }, &.{
        .{ .start = 0x1000, .size = page_size },
        .{ .start = 0x100000 + 50 * page_size, .size = 100 * page_size },
        .{ .start = 0x100000 + 199 * page_size, .size = page_size },
    });
    for (0..a.total_pages) |first| {
        const base = for (a.regions[0..a.region_count]) |r| {
            if (first >= r.first and first - r.first < r.count) break r.base + (first - r.first) * page_size;
        } else unreachable;
        for ([_]usize{ 1, 63, 64, 65, 1000 }) |limit| {
            const run = a.uniformRun(first, limit).?;
            try t.expectEqual(base, run.base);
            try t.expect(run.count >= 1 and run.count <= limit);
            for (0..run.count) |i|
                try t.expectEqual(run.reserved, a.state(base + i * page_size) == .reserved);
            // Máximo: lo siguiente cambia de estado o sale de la región.
            if (run.count < limit) {
                const next = a.state(base + run.count * page_size);
                try t.expect(next == .outside or run.reserved != (next == .reserved));
            }
        }
    }
    try t.expect(a.uniformRun(a.total_pages, 1) == null);
}

test "consulta por palabras: 512 hojas alineadas, 8/9 palabras, asignadas y márgenes" {
    const t = @import("std").testing;
    var a: Allocator = undefined;
    const base: u64 = 0x200000;
    try a.init(&.{.{ .start = base, .size = 600 * page_size }}, &.{
        .{ .start = base + 512 * page_size, .size = 1 },
    });
    _ = a.allocate() orelse return error.OutOfMemory;
    var slow: usize = 0;
    var fast: usize = 0;
    try t.expect(a.unreservedRun(0, base, 512, false, true, &slow));
    try t.expect(a.unreservedRun(0, base, 512, true, true, &fast));
    try t.expectEqual(@as(usize, 512), slow);
    try t.expectEqual(@as(usize, 8), fast);
    try t.expect(!a.unreservedRun(1, base + page_size, 512, true, false, &fast));
    try t.expect(!a.unreservedRun(0, base, 0, true, false, &fast));
    try t.expect(!a.unreservedRun(599, base + 599 * page_size, 2, true, false, &fast));
    try t.expect(!a.unreservedRun(0, base + 1, 1, true, false, &fast));
    try t.expect(!a.unreservedRun(600, base, 1, true, false, &fast));
    try t.expect(!a.unreservedRun(0, ~@as(u64, 0) - (page_size - 1), 2, true, false, &fast));
    try t.expectEqual(@as(usize, 8), fast); // instrumentación eliminable

    // Tres páginas anteriores desplazan el índice lógico, aunque PA esté
    // alineada a 2 MiB. Dos regiones físicamente adyacentes deben funcionar.
    try a.init(&.{
        .{ .start = base + 257 * page_size, .size = 343 * page_size },
        .{ .start = base, .size = 257 * page_size },
        .{ .start = 0x1000, .size = 3 * page_size },
    }, &.{.{ .start = base - 1, .size = 1 }});
    fast = 0;
    try t.expect(a.unreservedRun(3, base, 512, true, true, &fast));
    try t.expectEqual(@as(usize, 9), fast);
    try t.expect(!a.unreservedRun(2, 0x3000, 512, true, false, &fast));
    try t.expect(!a.unreservedRun(3, base + page_size, 512, true, false, &fast));
}

test "consulta por palabras: diferencial determinista con reservas parciales y huecos" {
    const t = @import("std").testing;
    var a: Allocator = undefined;
    const base: u64 = 0x1000;
    try a.init(&.{
        .{ .start = base + 67 * page_size, .size = 70 * page_size },
        .{ .start = base, .size = 67 * page_size },
        .{ .start = base + 140 * page_size, .size = 131 * page_size },
    }, &.{
        .{ .start = base + 64 * page_size - 1, .size = 2 },
        .{ .start = base + 72 * page_size, .size = 1 },
        .{ .start = base + 142 * page_size + 1, .size = 1 },
    });
    _ = a.allocate() orelse return error.OutOfMemory;
    var ignored: usize = 0;
    var pass: usize = 0;
    var fail: usize = 0;
    // Todos los índices iniciales, longitudes que cruzan bits/palabras,
    // últimos bits de la región, agujeros y extremos de bitmap.
    for (0..a.total_pages + 1) |first| {
        const addr = a.addressAt(first) orelse base;
        for ([_]usize{0, 1, 2, 3, 7, 31, 63, 64, 65, 127, 128, 129, 256, 512}) |count| {
            const expected = a.unreservedRun(first, addr, count, false, false, &ignored);
            try t.expectEqual(expected, a.unreservedRun(first, addr, count, true, false, &ignored));
            if (expected) pass += 1 else fail += 1;
        }
    }
    var seed: u32 = 0x4e414e4f;
    for (0..4096) |_| {
        seed = seed *% 1664525 +% 1013904223;
        const first = @as(usize, seed) % (a.total_pages + 2);
        seed = seed *% 1664525 +% 1013904223;
        const count = @as(usize, seed) % 300;
        const addr = a.addressAt(first) orelse base;
        const expected = a.unreservedRun(first, addr, count, false, false, &ignored);
        try t.expectEqual(expected, a.unreservedRun(first, addr, count, true, false, &ignored));
        if (expected) pass += 1 else fail += 1;
    }
    try t.expect(pass > 0 and fail > 0);
    try t.expectEqual(@as(usize, 0), ignored);
}
