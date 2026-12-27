//! Traducción etapa 1 EL1, TTBR0, VA de 39 bits, PA de 32 bits, gránulo de 4 KiB.
//! Constructor offline: nunca modificar tablas activas con esta API.
pub const page_size: u64 = 4096;
pub const block_size: u64 = 2 * 1024 * 1024;
pub const va_limit: u64 = 1 << 39;
pub const pa_limit: u64 = 1 << 32;
pub const address_mask: u64 = 0x0000_ffff_ffff_f000;
pub const max_tables = 96;
pub const Table = [512]u64;
pub const Size = enum { page, block };

pub const Kind = enum {
    code,
    rodata,
    data,
    device,

    fn attributes(self: Kind) u64 {
        const af: u64 = 1 << 10;
        const uxn: u64 = 1 << 54;
        const pxn: u64 = 1 << 53;
        const ro: u64 = 1 << 7; // AP=10: EL1 solo lectura, EL0 sin acceso.
        const normal: u64 = (1 << 2) | (3 << 8); // AttrIndx=1, Inner Shareable.
        return af | uxn | switch (self) {
            .code => normal | ro,
            .rodata => normal | ro | pxn,
            .data => normal | pxn,
            .device => (2 << 8) | pxn, // AttrIndx=0, Device-nGnRnE.
        };
    }
};

pub const mair: u64 = 0xff00; // índice 0=Device-nGnRnE; índice 1=Normal WB/WA.
pub const tcr: u64 = 25 | (1 << 8) | (1 << 10) | (3 << 12) | // T0SZ=25, TG0=4KiB, WBWA, ISH
    (25 << 16) | (1 << 23) | (1 << 24) | (1 << 26) | (3 << 28) | (2 << 30); // TTBR1 deshabilitado, TG1=4KiB, IPS=0
pub const sctlr_enabled: u64 = (1 << 0) | (1 << 2) | (1 << 12) | (1 << 19); // M, C, I, WXN

pub fn descriptor(pa: u64, size: Size, kind: Kind) !u64 {
    const alignment = if (size == .page) page_size else block_size;
    if (pa >= pa_limit or pa % alignment != 0) return error.InvalidPhysicalAddress;
    return pa | kind.attributes() | @as(u64, if (size == .page) 3 else 1);
}

fn index(va: u64, shift: u6) usize {
    return @intCast((va >> shift) & 511);
}

pub const Builder = struct {
    root: u64 = 0,
    frames: [max_tables]u64 = undefined,
    table_count: usize = 0,
    pages: usize = 0,
    blocks: usize = 0,

    /// storage debe ofrecer alloc() !u64, release(u64) void y table(u64) *Table.
    pub fn init(self: *Builder, storage: anytype) !void {
        self.* = .{};
        self.root = try self.newTable(storage);
    }

    fn newTable(self: *Builder, storage: anytype) !u64 {
        if (self.table_count == self.frames.len) return error.TableCapacityExceeded;
        const pa = try storage.alloc();
        if (pa >= pa_limit or pa % page_size != 0) {
            storage.release(pa);
            return error.InvalidTableAddress;
        }
        @memset(storage.table(pa), 0);
        self.frames[self.table_count] = pa;
        self.table_count += 1;
        return pa;
    }

    /// Solo antes de activar la MMU: devolver todas las tablas tras error.
    pub fn deinit(self: *Builder, storage: anytype) void {
        while (self.table_count != 0) {
            self.table_count -= 1;
            storage.release(self.frames[self.table_count]);
        }
        self.root = 0;
        self.pages = 0;
        self.blocks = 0;
    }

    fn child(self: *Builder, storage: anytype, parent: u64, at: usize) !u64 {
        const entry = &storage.table(parent)[at];
        if (entry.* == 0) {
            const pa = try self.newTable(storage);
            entry.* = pa | 3;
            return pa;
        }
        if (entry.* & 3 != 3) return error.MappingConflict;
        return entry.* & address_mask;
    }

    /// No reemplaza entradas ni divide bloques: las políticas se calculan antes.
    pub fn map(self: *Builder, storage: anytype, va: u64, pa: u64, size: Size, kind: Kind) !void {
        if (self.table_count == 0) return error.Uninitialized;
        const alignment = if (size == .page) page_size else block_size;
        if (va >= va_limit or va % alignment != 0) return error.InvalidVirtualAddress;
        const leaf = try descriptor(pa, size, kind);
        const l2 = try self.child(storage, self.root, index(va, 30));
        if (size == .block) {
            const slot = &storage.table(l2)[index(va, 21)];
            if (slot.* != 0) return error.MappingConflict;
            slot.* = leaf;
            self.blocks += 1;
        } else {
            const l3 = try self.child(storage, l2, index(va, 21));
            const slot = &storage.table(l3)[index(va, 12)];
            if (slot.* != 0) return error.MappingConflict;
            slot.* = leaf;
            self.pages += 1;
        }
    }

    const Leaf = struct { bits: u64, size: Size };

    fn leaf(self: *const Builder, storage: anytype, va: u64) ?Leaf {
        if (self.table_count == 0 or va >= va_limit) return null;
        const l1 = storage.table(self.root)[index(va, 30)];
        if (l1 & 3 != 3) return null;
        const l2 = storage.table(l1 & address_mask)[index(va, 21)];
        if (l2 & 3 == 1) return .{ .bits = l2, .size = .block };
        if (l2 & 3 != 3) return null;
        const l3 = storage.table(l2 & address_mask)[index(va, 12)];
        if (l3 & 3 != 3) return null;
        return .{ .bits = l3, .size = .page };
    }

    /// Consulta software de las tablas; la prueba en QEMU usa AT y PAR_EL1.
    pub fn resolve(self: *const Builder, storage: anytype, va: u64) ?u64 {
        const entry = self.leaf(storage, va) orelse return null;
        const alignment = if (entry.size == .page) page_size else block_size;
        return (entry.bits & address_mask) + va % alignment;
    }

    /// Asegura que la hoja real describe memoria Normal, identidad, RW/NX,
    /// sin permisos EL0. No modifica las tablas activas.
    pub fn isIdentityData(self: *const Builder, storage: anytype, va: u64) bool {
        const entry = self.leaf(storage, va) orelse return false;
        const alignment = if (entry.size == .page) page_size else block_size;
        const expected = descriptor(va & ~(alignment - 1), entry.size, .data) catch return false;
        return entry.bits == expected;
    }

};

const Fake = struct {
    tables: [8]Table = undefined,
    count: usize = 0,
    limit: usize = 8,

    fn alloc(self: *Fake) !u64 {
        if (self.count == self.limit) return error.OutOfMemory;
        self.count += 1;
        return @as(u64, self.count) * page_size;
    }
    fn release(self: *Fake, pa: u64) void {
        // Builder devuelve las tablas en orden inverso.
        if (pa == @as(u64, self.count) * page_size) self.count -= 1;
    }
    fn table(self: *Fake, pa: u64) *Table {
        return &self.tables[@intCast(pa / page_size - 1)];
    }
};

test "descriptores: RO/X, RO/NX, RW/NX, Device y límites" {
    const t = @import("std").testing;
    const code = try descriptor(0x40100000, .page, .code);
    const ro: u64 = try descriptor(0x40101000, .page, .rodata);
    const data = try descriptor(0x40200000, .block, .data);
    const device = try descriptor(0x09000000, .page, .device);
    try t.expectEqual(@as(u64, 0x40100000), code & address_mask);
    try t.expect(code & (1 << 53) == 0 and code & (1 << 54) != 0 and code & (1 << 7) != 0);
    try t.expect(ro & (1 << 53) != 0 and ro & (1 << 7) != 0);
    try t.expect(data & 3 == 1 and data & (1 << 53) != 0 and data & (1 << 7) == 0);
    try t.expect(device & (7 << 2) == 0 and device & (1 << 53) != 0);
    try t.expectError(error.InvalidPhysicalAddress, descriptor(pa_limit, .page, .data));
    try t.expectError(error.InvalidPhysicalAddress, descriptor(4096, .block, .data));
}

test "tablas dispersas, alias, bloque y conflictos" {
    const t = @import("std").testing;
    var storage: Fake = .{};
    var builder: Builder = .{};
    try builder.init(&storage);
    defer builder.deinit(&storage);
    try builder.map(&storage, 0x40100000, 0x40100000, .page, .code);
    try builder.map(&storage, 0x40101000, 0x40101000, .page, .data);
    try builder.map(&storage, 0x40200000, 0x40200000, .block, .data);
    try builder.map(&storage, 0x80000000, 0x40300000, .page, .rodata);
    try t.expectEqual(@as(?u64, 0x40300123), builder.resolve(&storage, 0x80000123));
    try t.expectEqual(@as(?u64, 0x403fffff), builder.resolve(&storage, 0x403fffff));
    try t.expect(builder.resolve(&storage, 0x40000000) == null);
    try t.expect(builder.isIdentityData(&storage, 0x40300000));
    try t.expect(builder.isIdentityData(&storage, 0x40101000));
    try t.expect(!builder.isIdentityData(&storage, 0x40100000));
    try t.expect(!builder.isIdentityData(&storage, 0x80000000));
    try t.expect(!builder.isIdentityData(&storage, 0x40000000));
    try t.expect(builder.resolve(&storage, va_limit) == null);
    try t.expectEqual(@as(usize, 5), builder.table_count);
    try t.expectError(error.MappingConflict, builder.map(&storage, 0x40201000, 0x40201000, .page, .data));
    try t.expectError(error.MappingConflict, builder.map(&storage, 0x40000000, 0x40000000, .block, .data));
    try t.expectError(error.MappingConflict, builder.map(&storage, 0x40100000, 0x40100000, .page, .code));
    try t.expectError(error.InvalidVirtualAddress, builder.map(&storage, va_limit, 0, .page, .data));
}

test "agotamiento de tablas y limpieza" {
    const t = @import("std").testing;
    var storage: Fake = .{ .limit = 2 };
    var builder: Builder = .{};
    try builder.init(&storage);
    try t.expectError(error.OutOfMemory, builder.map(&storage, 0x40100000, 0x40100000, .page, .data));
    try t.expectEqual(@as(usize, 2), builder.table_count);
    builder.deinit(&storage);
    try t.expectEqual(@as(usize, 0), storage.count);
}
