//! Lector mínimo de DTB v17: solo RAM y reservas físicas, sin heap.
//! Límite del input establecido por el llamante; nunca sigue punteros del DTB.

const region = @import("region.zig");
const MemoryMap = region.MemoryMap;

const magic = 0xd00dfeed;
const header_size = 40;

fn be32(bytes: []const u8) u32 {
    return (@as(u32, bytes[0]) << 24) | (@as(u32, bytes[1]) << 16) |
        (@as(u32, bytes[2]) << 8) | @as(u32, bytes[3]);
}

fn be64(bytes: []const u8) u64 {
    return (@as(u64, be32(bytes[0..4])) << 32) | be32(bytes[4..8]);
}

fn eql(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (x != y) return false;
    return true;
}

fn begins(a: []const u8, prefix: []const u8) bool {
    return a.len >= prefix.len and eql(a[0..prefix.len], prefix);
}

fn cString(data: []const u8, offset: usize) ![]const u8 {
    if (offset >= data.len) return error.InvalidString;
    var end = offset;
    while (end < data.len and data[end] != 0) : (end += 1) {}
    if (end == data.len) return error.InvalidString;
    return data[offset..end];
}

fn cellCount(data: []const u8) !u32 {
    if (data.len != 4) return error.InvalidCells;
    const value = be32(data);
    if (value < 1 or value > 2) return error.UnsupportedCells;
    return value;
}

fn enabled(value: []const u8) !bool {
    const name = try cString(value, 0);
    if (name.len + 1 != value.len) return error.InvalidString;
    return eql(name, "okay") or eql(name, "ok");
}

const Reader = struct {
    bytes: []const u8,
    pos: usize = 0,

    fn take(self: *Reader, amount: usize) ![]const u8 {
        if (amount > self.bytes.len - self.pos) return error.Truncated;
        const part = self.bytes[self.pos..][0..amount];
        self.pos += amount;
        return part;
    }

    fn word(self: *Reader) !u32 {
        return be32(try self.take(4));
    }

    fn wide(self: *Reader) !u64 {
        return be64(try self.take(8));
    }

    fn pad(self: *Reader) !void {
        const n = (4 - (self.pos & 3)) & 3;
        // libfdt puede dejar bytes residuales al modificar propiedades.
        // No son parte del valor: comprobar el límite, no su contenido.
        _ = try self.take(n);
    }

    fn name(self: *Reader) ![]const u8 {
        const result = try cString(self.bytes, self.pos);
        _ = try self.take(result.len + 1);
        try self.pad();
        return result;
    }

    fn cells(self: *Reader, count: u32) !u64 {
        return if (count == 1) try self.word() else if (count == 2) try self.wide() else error.UnsupportedCells;
    }
};

const Node = struct {
    memory_name: bool = false,
    memory_type: bool = false,
    reserved_parent: bool = false,
    active: bool = true,
    reg: ?[]const u8 = null,
    children_started: bool = false,
    ranges: bool = false,
    addr_cells: u32 = 0,
    size_cells: u32 = 0,

    fn prop(self: *Node, name: []const u8, value: []const u8) !void {
        if (self.children_started) return error.PropertyAfterChild;
        if (eql(name, "reg")) {
            if (self.reg != null) return error.DuplicateProperty;
            self.reg = value;
        } else if (eql(name, "status")) {
            self.active = try enabled(value);
        } else if (eql(name, "device_type")) {
            self.memory_type = eql(value, "memory\x00");
        } else if (self.reserved_parent) {
            if (eql(name, "#address-cells")) {
                self.addr_cells = try cellCount(value);
            } else if (eql(name, "#size-cells")) {
                self.size_cells = try cellCount(value);
            } else if (eql(name, "ranges")) {
                if (value.len != 0) return error.UnsupportedReservedTranslation;
                self.ranges = true;
            }
        }
    }

    fn validateReserved(self: Node, addr_cells: u32, size_cells: u32) !void {
        if (self.active and (!self.ranges or self.addr_cells != addr_cells or self.size_cells != size_cells))
            return error.UnsupportedReservedTranslation;
    }
};

fn addReg(map: *MemoryMap, bytes: []const u8, addr_cells: u32, size_cells: u32, reserved: bool) !void {
    const tuple_size: usize = @as(usize, addr_cells + size_cells) * 4;
    if (bytes.len == 0 or bytes.len % tuple_size != 0) return error.InvalidReg;
    var data = Reader{ .bytes = bytes };
    while (data.pos < bytes.len) {
        const start = try data.cells(addr_cells);
        const size = try data.cells(size_cells);
        const range = region.Range{ .start = start, .size = size };
        if (reserved) try map.addReserved(range) else try map.addRam(range);
    }
}

/// Devuelve error ante blob incompleto o una reserva que no podemos interpretar.
/// En caso de error no debe utilizarse un mapa parcial.
pub fn parse(input: []const u8, map: *MemoryMap) !void {
    map.* = .{};
    if (input.len < header_size or be32(input[0..4]) != magic) return error.InvalidHeader;
    const total: usize = be32(input[4..8]);
    const structure_offset: usize = be32(input[8..12]);
    const strings_offset: usize = be32(input[12..16]);
    const reserve_offset: usize = be32(input[16..20]);
    const version = be32(input[20..24]);
    const compatible = be32(input[24..28]);
    const strings_size: usize = be32(input[32..36]);
    const structure_size: usize = be32(input[36..40]);

    if (version < 17 or compatible > 17 or compatible > version) return error.UnsupportedVersion;
    if (total < header_size or total > input.len) return error.Truncated;
    if (reserve_offset < header_size or reserve_offset % 8 != 0 or
        structure_offset < reserve_offset or structure_offset % 4 != 0 or
        structure_size % 4 != 0 or strings_offset < structure_offset or strings_offset > total)
        return error.InvalidHeader;
    if (structure_size > strings_offset - structure_offset or strings_size > total - strings_offset)
        return error.InvalidHeader;

    const blob = input[0..total];
    map.dtb_size = total;
    // La lista de reserva usa pares BE64 y debe terminar antes de la estructura.
    var reservations = Reader{ .bytes = blob[reserve_offset..structure_offset] };
    while (true) {
        const start = try reservations.wide();
        const size = try reservations.wide();
        if (start == 0 and size == 0) break;
        try map.addReserved(.{ .start = start, .size = size });
    }

    const strings = blob[strings_offset..][0..strings_size];
    var data = Reader{ .bytes = blob[structure_offset..][0..structure_size] };
    var depth: usize = 0;
    var root_seen = false;
    var root_children_started = false;
    var root_addr_cells: u32 = 2;
    var root_size_cells: u32 = 1;
    var child: Node = .{};
    var reserved_child: Node = .{};
    var reserved_seen = false;
    while (data.pos < data.bytes.len) {
        switch (try data.word()) {
            1 => { // FDT_BEGIN_NODE
                const name = try data.name();
                switch (depth) {
                    0 => {
                        if (root_seen or name.len != 0) return error.InvalidStructure;
                        root_seen = true;
                    },
                    1 => {
                        root_children_started = true;
                        child = .{
                            .memory_name = eql(name, "memory") or begins(name, "memory@"),
                            .reserved_parent = eql(name, "reserved-memory"),
                        };
                        if (child.reserved_parent) {
                            if (reserved_seen) return error.DuplicateReservedNode;
                            reserved_seen = true;
                        }
                    },
                    2 => {
                        child.children_started = true;
                        if (child.reserved_parent) {
                            try child.validateReserved(root_addr_cells, root_size_cells);
                            reserved_child = .{};
                        }
                    },
                    3 => {
                        if (child.reserved_parent and child.active)
                            return error.UnsupportedReservedChild;
                    },
                    else => {},
                }
                depth += 1;
                if (depth > 64) return error.TooDeep;
            },
            2 => { // FDT_END_NODE
                if (depth == 0) return error.InvalidStructure;
                if (depth == 3 and child.reserved_parent and child.active and reserved_child.active) {
                    const reg = reserved_child.reg orelse return error.UnsupportedDynamicReservation;
                    try addReg(map, reg, root_addr_cells, root_size_cells, true);
                }
                if (depth == 2 and child.active) {
                    if (child.reserved_parent) {
                        try child.validateReserved(root_addr_cells, root_size_cells);
                    } else if (child.memory_type or child.memory_name) {
                        if (!child.memory_type) return error.InvalidMemoryNode;
                        const reg = child.reg orelse return error.InvalidMemoryNode;
                        try addReg(map, reg, root_addr_cells, root_size_cells, false);
                    }
                }
                depth -= 1;
            },
            3 => { // FDT_PROP
                if (depth == 0) return error.InvalidStructure;
                const len: usize = try data.word();
                const nameoff: usize = try data.word();
                const name = try cString(strings, nameoff);
                const value = try data.take(len);
                try data.pad();
                switch (depth) {
                    1 => {
                        if (root_children_started) return error.PropertyAfterChild;
                        if (eql(name, "#address-cells")) root_addr_cells = try cellCount(value);
                        if (eql(name, "#size-cells")) root_size_cells = try cellCount(value);
                    },
                    2 => try child.prop(name, value),
                    3 => if (child.reserved_parent and child.active) try reserved_child.prop(name, value),
                    else => {},
                }
            },
            4 => {}, // FDT_NOP
            9 => { // FDT_END
                if (!root_seen or depth != 0 or data.pos != data.bytes.len)
                    return error.InvalidStructure;
                if (map.ram_count == 0) return error.NoMemory;
                return;
            },
            else => return error.InvalidToken,
        }
    }
    return error.InvalidStructure;
}

test "DTB v17: RAM y dos clases de reserva" {
    const t = @import("std").testing;
    const fixture = @import("fdt_fixture.zig");
    var map: MemoryMap = undefined;
    try parse(&fixture.valid, &map);
    try t.expectEqual(@as(usize, fixture.valid.len), map.dtb_size);
    try t.expectEqual(@as(usize, 1), map.ram_count);
    try t.expectEqual(@as(usize, 2), map.reserved_count);
    try t.expectEqual(region.Range{ .start = 0x40000000, .size = 32 * 1024 * 1024 }, map.ram[0]);
    try t.expectEqual(region.Range{ .start = 0x40002000, .size = 0x1000 }, map.reserved[0]);
    try t.expectEqual(region.Range{ .start = 0x40100000, .size = 0x2000 }, map.reserved[1]);
    // Los bytes de relleno no forman parte del nombre.
    var padded = fixture.valid;
    padded[77] = 0xab;
    try parse(&padded, &map);
    try t.expectEqual(@as(usize, 1), map.ram_count);
}

test "DTB truncado, cabecera o token inválido y reserva dinámica" {
    const t = @import("std").testing;
    const fixture = @import("fdt_fixture.zig");
    var map: MemoryMap = undefined;
    try t.expectError(error.Truncated, parse(fixture.valid[0..fixture.valid.len - 1], &map));
    var bad = fixture.valid;
    bad[0] = 0;
    try t.expectError(error.InvalidHeader, parse(&bad, &map));
    bad = fixture.valid;
    bad[12] = 0xff; // off_dt_strings fuera del blob.
    try t.expectError(error.InvalidHeader, parse(&bad, &map));
    bad = fixture.valid;
    bad[75] = 0xff; // Primer token (offset de estructura 72).
    try t.expectError(error.InvalidToken, parse(&bad, &map));
    try t.expectError(error.UnsupportedDynamicReservation, parse(&fixture.dynamic, &map));
}
