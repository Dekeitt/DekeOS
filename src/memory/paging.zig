//! Traducción etapa 1, PA de 32 bits, gránulo de 4 KiB. El kernel va en TTBR0, con VA
//! bajas de 32 bits; EL0, en TTBR1, con una ventana alta de 32 MiB por proceso.
//! Constructor offline y ramas de usuario desmontables. Publicación en virtual.zig.
pub const page_size: u64 = 4096;
pub const block_size: u64 = 2 * 1024 * 1024;
pub const va_limit: u64 = 1 << 32;
/// Ventana de EL0: las últimas 32 MiB del espacio de 64 bits. Con T1SZ=39 el recorrido
/// empieza en L2 y la raíz son 16 entradas de 2 MiB, 128 bytes: a cada proceso le basta
/// una tabla de 4 KiB, la L3. Por debajo de la ventana, EL0 no tiene ninguna hoja.
pub const window_bits = 25;
pub const window_base: u64 = 0 -% (@as(u64, 1) << window_bits);
pub const window_entries = 1 << (window_bits - 21);
pub const window_root_size = window_entries * 8;
pub const window_mask: u64 = 0x0000_ffff_ffff_ffff & ~@as(u64, window_root_size - 1); // BADDR, sin ASID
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
    user_code,
    user_rodata,
    user_data,

    fn compute(self: Kind) u64 {
        const af: u64 = 1 << 10;
        const uxn: u64 = 1 << 54;
        const pxn: u64 = 1 << 53;
        const ro: u64 = 1 << 7; // AP=10: EL1 solo lectura, EL0 sin acceso.
        const normal: u64 = (1 << 2) | (3 << 8); // AttrIndx=1, Inner Shareable.
        const user: u64 = 1 << 6; // AP[1]=1: acceso EL0
        const ng: u64 = 1 << 11; // no global: el TLB la asocia al ASID del proceso
        return af | switch (self) {
            .code => normal | ro | uxn,
            .rodata => normal | ro | pxn | uxn,
            .data => normal | pxn | uxn,
            .device => (2 << 8) | pxn | uxn, // Device-nGnRnE
            .user_code => normal | ro | user | pxn | ng, // AP=11, RX EL0
            .user_rodata => normal | ro | user | pxn | uxn | ng,
            .user_data => normal | user | pxn | uxn | ng, // AP=01, RW/NX
        };
    }

    // Tabla calculada en compilación: descriptor() está en la ruta de cada SVC.
    const table = blk: {
        const kinds = @typeInfo(Kind).@"enum".fields;
        var values: [kinds.len]u64 = undefined;
        for (kinds) |field| values[field.value] = @as(Kind, @enumFromInt(field.value)).compute();
        break :blk values;
    };

    fn attributes(self: Kind) u64 {
        return table[@intFromEnum(self)];
    }
};

pub const mair: u64 = 0xff00; // índice 0=Device-nGnRnE; índice 1=Normal WB/WA.
pub const tcr: u64 = 32 | (1 << 8) | (1 << 10) | (3 << 12) | // T0SZ=32, TG0=4KiB, WBWA, ISH
    ((64 - window_bits) << 16) | (1 << 22) | (1 << 24) | (1 << 26) | (3 << 28) | (2 << 30); // T1SZ, A1=ASID de TTBR1, WBWA, ISH, TG1=4KiB, IPS=0
pub const sctlr_enabled: u64 = (1 << 0) | (1 << 2) | (1 << 12) | (1 << 19); // M, C, I, WXN

pub fn descriptor(pa: u64, size: Size, kind: Kind) !u64 {
    if (size == .block and (kind == .user_code or kind == .user_rodata or kind == .user_data)) return error.UserBlockUnsupported;
    const alignment = if (size == .page) page_size else block_size;
    if (pa >= pa_limit or pa % alignment != 0) return error.InvalidPhysicalAddress;
    return pa | kind.attributes() | @as(u64, if (size == .page) 3 else 1);
}

/// ¿Es `bits` exactamente la hoja de 4 KiB que descriptor() daría para `pa`?
fn isPage(bits: u64, pa: u64, kind: Kind) bool {
    return pa & ~(pa_limit - page_size) == 0 and bits == pa | kind.attributes() | 3;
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
        if (size == .page) return self.mapRun(storage, va, pa, 1, kind);
        if (self.table_count == 0) return error.Uninitialized;
        if (va >= va_limit or va % block_size != 0) return error.InvalidVirtualAddress;
        const desc = try descriptor(pa, .block, kind);
        const l2 = try self.child(storage, self.root, index(va, 30));
        const slot = &storage.table(l2)[index(va, 21)];
        if (slot.* != 0) return error.MappingConflict;
        slot.* = desc;
        self.blocks += 1;
    }

    /// `count` hojas contiguas dentro de una sola tabla L3: un único descenso y
    /// atributos calculados una vez. Un conflicto a mitad deja las anteriores
    /// escritas, igual que mapear página a página: el llamador abandona todo.
    pub fn mapRun(self: *Builder, storage: anytype, va: u64, pa: u64, count: usize, kind: Kind) !void {
        if (self.table_count == 0) return error.Uninitialized;
        if (va >= va_limit or va % page_size != 0 or count == 0 or count > 512 - index(va, 12))
            return error.InvalidVirtualAddress;
        if (pa >= pa_limit or @as(u64, count) * page_size > pa_limit - pa) return error.InvalidPhysicalAddress;
        var desc = try descriptor(pa, .page, kind);
        const l2 = try self.child(storage, self.root, index(va, 30));
        const l3 = try self.child(storage, l2, index(va, 21));
        for (storage.table(l3)[index(va, 12)..][0..count]) |*slot| {
            if (slot.* != 0) return error.MappingConflict;
            slot.* = desc;
            desc += page_size;
        }
        self.pages += count;
    }

    /// Descriptor de la hoja que traduce `va`, o 0. Sus dos bits bajos dicen el
    /// tamaño: 3 es una página y 1 un bloque de 2 MiB.
    fn leaf(self: *const Builder, storage: anytype, va: u64) u64 {
        if (self.table_count == 0 or va >= va_limit) return 0;
        const l1 = storage.table(self.root)[index(va, 30)];
        if (l1 & 3 != 3) return 0;
        const l2 = storage.table(l1 & address_mask)[index(va, 21)];
        if (l2 & 3 != 3) return if (l2 & 1 != 0) l2 else 0;
        const l3 = storage.table(l2 & address_mask)[index(va, 12)];
        return if (l3 & 3 == 3) l3 else 0;
    }

    fn leafSize(bits: u64) Size {
        return if (bits & 2 != 0) .page else .block;
    }

    /// Consulta software de las tablas; la prueba en QEMU usa AT y PAR_EL1.
    pub fn resolve(self: *const Builder, storage: anytype, va: u64) ?u64 {
        const bits = self.leaf(storage, va);
        if (bits == 0) return null;
        const alignment = if (leafSize(bits) == .page) page_size else block_size;
        return (bits & address_mask) + va % alignment;
    }

    /// Asegura que la hoja real describe memoria Normal, identidad, RW/NX,
    /// sin permisos EL0. No modifica las tablas activas.
    pub fn isIdentityData(self: *const Builder, storage: anytype, va: u64) bool {
        const bits = self.leaf(storage, va);
        if (bits == 0) return false;
        const size = leafSize(bits);
        const alignment = if (size == .page) page_size else block_size;
        const expected = descriptor(va & ~(alignment - 1), size, .data) catch return false;
        return bits == expected;
    }

    pub fn matchesPage(self: *const Builder, storage: anytype, va: u64, pa: u64, kind: Kind) bool {
        return isPage(self.leaf(storage, va), pa, kind);
    }

    /// Solo hoja identidad de 4 KiB: no dividir bloques activos en este hito.
    /// El llamador aplica break-before-make y TLBI antes de cambiar permisos.
    pub fn identityPageSlot(self: *const Builder, storage: anytype, pa: u64, kind: Kind) ?*u64 {
        if (pa % page_size != 0 or !self.matchesPage(storage, pa, pa, kind)) return null;
        const l1 = storage.table(self.root)[index(pa, 30)] & address_mask;
        const l2 = storage.table(l1)[index(pa, 21)] & address_mask;
        return &storage.table(l2)[index(pa, 12)];
    }

    pub fn mappedSize(self: *const Builder, storage: anytype, va: u64) ?Size {
        const bits = self.leaf(storage, va);
        return if (bits == 0) null else leafSize(bits);
    }

};

/// Raíz L2 de una ventana EL0. Vacía, la de «ningún proceso».
pub const WindowRoot = extern struct {
    entries: [window_entries]u64 align(window_root_size) = [_]u64{0} ** window_entries,

    pub fn matchesPage(self: *const WindowRoot, storage: anytype, va: u64, pa: u64, kind: Kind) bool {
        if (va < window_base) return false;
        const slot = &self.entries[@intCast((va - window_base) >> 21)]; // por valor copiaría la raíz
        const l2 = slot.*;
        if (l2 & 3 != 3) return false; // EL0 nunca usa bloques
        return isPage(storage.table(l2 & address_mask)[index(va, 12)], pa, kind);
    }
};

// Autoprueba estática: código, datos y pila en el primer L3 de la ventana.
// La rama se construye desconectada; el código no pertenece a la rama,
// es una página RO dedicada en el kernel. Datos/pila y tabla sí.
pub const user_code_va: u64 = window_base;
pub const user_guard_va: u64 = user_code_va + page_size;
pub const user_data_va: u64 = user_code_va + 2 * page_size;
pub const user_stack_va: u64 = user_code_va + 4 * page_size;
pub const user_stack_top: u64 = user_stack_va + page_size;
pub const user_frame_count: usize = 3;

pub const UserBranch = struct {
    frames: [user_frame_count]u64 = [_]u64{0} ** user_frame_count,
    count: usize = 0,
    asid: u8 = 0,

    pub fn create(storage: anytype, code_pa: u64) !UserBranch {
        const code = try descriptor(code_pa, .page, .user_code);
        var self: UserBranch = .{};
        errdefer self.destroy(storage);
        while (self.count < user_frame_count) {
            const pa = try storage.alloc();
            if (pa == 0 or pa >= pa_limit or pa % page_size != 0 or pa == code_pa) {
                storage.release(pa);
                return error.InvalidUserFrame;
            }
            @memset(storage.table(pa), 0);
            self.frames[self.count] = pa;
            self.count += 1;
        }
        const l3 = storage.table(self.frames[0]);
        l3[index(user_code_va, 12)] = code;
        l3[index(user_data_va, 12)] = try descriptor(self.dataPA(), .page, .user_data);
        l3[index(user_stack_va, 12)] = try descriptor(self.stackPA(), .page, .user_data);
        return self;
    }

    pub fn rootEntry(self: *const UserBranch) u64 {
        return self.frames[0] | 3;
    }

    pub fn dataPA(self: *const UserBranch) u64 {
        return self.frames[1];
    }

    pub fn stackPA(self: *const UserBranch) u64 {
        return self.frames[2];
    }

    /// Solo desconectada, y después de TLBI si estuvo activa.
    pub fn destroy(self: *UserBranch, storage: anytype) void {
        while (self.count != 0) {
            self.count -= 1;
            const pa = self.frames[self.count];
            @memset(storage.table(pa), 0);
            storage.release(pa);
            self.frames[self.count] = 0;
        }
    }
};


const Fake = struct {
    tables: [9]Table = undefined,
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

test "isPage equivale a comparar con descriptor()" {
    const t = @import("std").testing;
    for ([_]u64{ 0, 0x1000, 0x40100000, 0x40100001, 0x40100800, pa_limit - page_size, pa_limit, pa_limit + 0x1000, 1 << 48, @as(u64, 0) -% page_size }) |pa| {
        inline for (@typeInfo(Kind).@"enum".fields) |field| {
            const kind: Kind = @enumFromInt(field.value);
            const naive = pa | kind.attributes() | 3;
            if (descriptor(pa, .page, kind)) |bits| {
                try t.expect(isPage(bits, pa, kind));
                for ([_]u6{ 0, 1, 6, 7, 11, 12, 31, 53, 54 }) |bit| try t.expect(!isPage(bits ^ @as(u64, 1) << bit, pa, kind));
            } else |_| try t.expect(!isPage(naive, pa, kind));
        }
    }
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

test "tramo de hojas: idéntico a página a página, límites y conflicto" {
    const t = @import("std").testing;
    var one: Fake = .{};
    var run: Fake = .{};
    var by_page: Builder = .{};
    var by_run: Builder = .{};
    try by_page.init(&one);
    defer by_page.deinit(&one);
    try by_run.init(&run);
    defer by_run.deinit(&run);
    // Último tramo posible de una L3: acaba justo en la frontera de 2 MiB.
    const base: u64 = 0x40200000 - 7 * page_size;
    for (0..7) |i| try by_page.map(&one, base + i * page_size, base + i * page_size, .page, .rodata);
    try by_run.mapRun(&run, base, base, 7, .rodata);
    try t.expectEqual(by_page.pages, by_run.pages);
    try t.expectEqual(by_page.table_count, by_run.table_count);
    for (0..9) |i| {
        const va = base - page_size + i * page_size;
        try t.expectEqual(by_page.resolve(&one, va), by_run.resolve(&run, va));
        try t.expectEqual(i >= 1 and i < 8, by_run.matchesPage(&run, va, va, .rodata));
    }
    try t.expectError(error.InvalidVirtualAddress, by_run.mapRun(&run, base, base, 8, .data)); // cruza la L3
    try t.expectError(error.InvalidVirtualAddress, by_run.mapRun(&run, base, base, 0, .data));
    try t.expectError(error.InvalidVirtualAddress, by_run.mapRun(&run, base + 1, base, 1, .data));
    try t.expectError(error.InvalidVirtualAddress, by_run.mapRun(&run, va_limit, base, 1, .data));
    try t.expectError(error.InvalidPhysicalAddress, by_run.mapRun(&run, 0x40000000, pa_limit - page_size, 2, .data));
    try t.expectError(error.InvalidPhysicalAddress, by_run.mapRun(&run, 0x40000000, pa_limit, 1, .data));
    try t.expectError(error.MappingConflict, by_run.mapRun(&run, base - page_size, base - page_size, 2, .data));
    try t.expect(by_run.matchesPage(&run, base, base, .rodata)); // lo ya mapeado no cambia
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

test "EL0: AP, UXN/PXN, nG y hojas separadas" {
    const t = @import("std").testing;
    const rx = try descriptor(0x40100000, .page, .user_code);
    const rw = try descriptor(0x40200000, .page, .user_data);
    const kernel = try descriptor(0x40100000, .page, .code);
    try t.expectEqual(@as(u64, 3), rx >> 6 & 3);
    try t.expectEqual(@as(u64, 1), rw >> 6 & 3);
    try t.expectEqual(@as(u64, 2), kernel >> 6 & 3);
    try t.expect(rx & (1 << 54) == 0 and rx & (1 << 53) != 0 and rx & (1 << 11) != 0);
    try t.expect(rw & (1 << 54) != 0 and rw & (1 << 53) != 0 and rw & (1 << 11) != 0);
    try t.expectError(error.UserBlockUnsupported, descriptor(0x40200000, .block, .user_data));

    var storage: Fake = .{};
    var builder: Builder = .{};
    try builder.init(&storage);
    defer builder.deinit(&storage);
    try builder.map(&storage, 0x40100000, 0x40100000, .page, .rodata);
    var branch = try UserBranch.create(&storage, 0x40100000);
    try t.expectEqual(@as(usize, 6), storage.count);
    var root: WindowRoot = .{};
    root.entries[0] = branch.rootEntry();
    try t.expect(root.matchesPage(&storage, user_code_va, 0x40100000, .user_code));
    try t.expect(root.matchesPage(&storage, user_data_va, branch.dataPA(), .user_data));
    try t.expect(root.matchesPage(&storage, user_stack_va, branch.stackPA(), .user_data));
    try t.expect(branch.dataPA() != branch.stackPA());
    for ([_]u64{ user_guard_va, user_stack_top }) |va|
        try t.expectEqual(@as(u64, 0), storage.table(branch.frames[0])[index(va, 12)]);
    try t.expect(builder.matchesPage(&storage, 0x40100000, 0x40100000, .rodata));
    branch.destroy(&storage);
    try t.expectEqual(@as(usize, 3), storage.count);
    try t.expect(builder.resolve(&storage, user_code_va) == null);
}

test "EL0: agotamiento de rama desconectada revierte todos los marcos" {
    const t = @import("std").testing;
    for (0..user_frame_count) |limit| {
        var storage: Fake = .{ .limit = limit };
        try t.expectError(error.OutOfMemory, UserBranch.create(&storage, 0x40100000));
        try t.expectEqual(@as(usize, 0), storage.count);
    }
}

// Rama de proceso independiente de la prueba estática: máximo 16 páginas
// de imagen y una de pila, todas dentro del primer L3 de la ventana.
pub const process_max_image_pages = 16;
pub const process_max_pages = process_max_image_pages + 1;
pub const process_stack_va: u64 = window_base + block_size - 2 * page_size;
pub const process_stack_top: u64 = process_stack_va + page_size;
pub const process_guard_va: u64 = process_stack_va - page_size;
/// Con `pa`, la página es de la imagen del kernel: se mapea sin poseerla. 32 bits:
/// la lista vive en la pila de arranque, que en Debug va justa.
pub const PageSpec = struct { va: u64, pa: u32 = 0, kind: Kind };
/// Desplazamiento en la ventana y PA en 32 bits: con 17 por proceso, la mitad de
/// tamaño se nota en .bss.
pub const ImageMapping = struct {
    offset: u32,
    pa: u32,
    kind: Kind,
    sealed: bool = false,
    borrowed: bool = false,

    pub fn va(self: *const ImageMapping) u64 {
        return window_base + self.offset;
    }
};

pub const ProcessBranch = struct {
    asid: u8 = 0, // elige también la raíz de TTBR1; 0 es la vacía, sin proceso
    frames: [process_max_pages + 1]u64 = undefined,
    frame_count: usize = 0,
    mappings: [process_max_pages]ImageMapping = undefined,
    count: usize = 0,
    borrowed: usize = 0, // de `count`, las que no están en `frames`

    fn newFrame(self: *ProcessBranch, storage: anytype) !u64 {
        if (self.frame_count == self.frames.len) return error.ProcessCapacity;
        const pa = try storage.alloc();
        if (pa == 0 or pa >= pa_limit or pa % page_size != 0) {
            storage.release(pa);
            return error.InvalidProcessFrame;
        }
        // El PMM garantiza unicidad. No liberar una segunda vez si falla
        // su contrato interno.
        for (self.frames[0..self.frame_count]) |old| {
            if (old == pa) return error.DuplicateProcessFrame;
        }
        self.frames[self.frame_count] = pa;
        self.frame_count += 1;
        @memset(storage.table(pa), 0);
        return pa;
    }

    fn addPage(self: *ProcessBranch, storage: anytype, spec: PageSpec) !void {
        if (self.count == self.mappings.len or spec.va < user_code_va or
            spec.va >= process_stack_top or spec.va % page_size != 0 or
            (spec.kind != .user_code and spec.kind != .user_rodata and spec.kind != .user_data))
            return error.InvalidProcessPage;
        // Lo prestado nunca se escribe.
        if (spec.pa != 0 and spec.kind == .user_data) return error.InvalidProcessPage;
        const l3 = storage.table(self.frames[0]);
        const slot = &l3[index(spec.va, 12)];
        if (slot.* != 0) return error.MappingConflict;
        const pa = if (spec.pa != 0) spec.pa else try self.newFrame(storage);
        slot.* = try descriptor(pa, .page, spec.kind);
        self.mappings[self.count] = .{ .offset = @intCast(spec.va - window_base), .pa = @intCast(pa), .kind = spec.kind, .borrowed = spec.pa != 0 };
        self.count += 1;
        self.borrowed += @intFromBool(spec.pa != 0);
    }

    pub fn createInto(self: *ProcessBranch, storage: anytype, specs: []const PageSpec) !void {
        self.frame_count = 0;
        self.count = 0;
        self.borrowed = 0;
        if (specs.len == 0 or specs.len > process_max_image_pages) return error.ProcessCapacity;
        errdefer self.destroy(storage);
        _ = try self.newFrame(storage); // tabla L3
        for (specs) |spec| {
            if (spec.va >= process_guard_va) return error.InvalidProcessPage;
            try self.addPage(storage, spec);
        }
        try self.addPage(storage, .{ .va = process_stack_va, .kind = .user_data });
    }

    pub fn create(storage: anytype, specs: []const PageSpec) !ProcessBranch {
        var self: ProcessBranch = .{};
        try self.createInto(storage, specs);
        return self;
    }

    pub fn rootEntry(self: *const ProcessBranch) u64 {
        return self.frames[0] | 3;
    }

    pub fn paFor(self: *const ProcessBranch, va: u64) ?u64 {
        const base = va & ~(page_size - 1);
        for (self.mappings[0..self.count]) |mapping| {
            if (mapping.va() == base) return mapping.pa + va % page_size;
        }
        return null;
    }

    /// Solo desconectada, con alias RW restaurados y TLBI ya completado.
    pub fn destroy(self: *ProcessBranch, storage: anytype) void {
        while (self.frame_count != 0) {
            self.frame_count -= 1;
            const pa = self.frames[self.frame_count];
            @memset(storage.table(pa), 0);
            storage.release(pa);
        }
        self.count = 0;
        self.borrowed = 0;
    }

    /// Una tabla y un marco por cada página que no es prestada.
    pub fn complete(self: *const ProcessBranch) bool {
        return self.count != 0 and self.frame_count + self.borrowed == self.count + 1;
    }
};

test "proceso: RX, R/NX, RW/NX, guardia, pila y retirada" {
    const t = @import("std").testing;
    var storage: Fake = .{};
    var builder: Builder = .{};
    try builder.init(&storage);
    defer builder.deinit(&storage);
    const specs = [_]PageSpec{
        .{ .va = user_code_va, .kind = .user_code },
        .{ .va = user_code_va + page_size, .kind = .user_rodata },
        .{ .va = user_code_va + 3 * page_size, .kind = .user_data },
    };
    var branch = try ProcessBranch.create(&storage, &specs);
    try t.expectEqual(@as(usize, 5), branch.frame_count);
    try t.expectEqual(@as(usize, 4), branch.count);
    var root: WindowRoot = .{};
    root.entries[0] = branch.rootEntry();
    for (branch.mappings[0..branch.count]) |mapping| {
        try t.expect(root.matchesPage(&storage, mapping.va(), mapping.pa, mapping.kind));
        try t.expect(!(WindowRoot{}).matchesPage(&storage, mapping.va(), mapping.pa, mapping.kind));
        try t.expect(builder.resolve(&storage, mapping.va()) == null);
        try t.expectEqual(@as(?u64, mapping.pa + 17), branch.paFor(mapping.va() + 17));
    }
    const l3 = storage.table(branch.frames[0]);
    for ([_]u64{ process_guard_va, process_stack_top, user_code_va + 2 * page_size }) |va|
        try t.expectEqual(@as(u64, 0), l3[index(va, 12)]);
    branch.destroy(&storage);
    try t.expectEqual(@as(usize, 1), storage.count);
}

test "proceso: páginas prestadas, sin poseerlas ni limpiarlas" {
    const t = @import("std").testing;
    var storage: Fake = .{};
    const code: u64 = 0x40100000;
    var branch = try ProcessBranch.create(&storage, &.{
        .{ .va = user_code_va, .kind = .user_code, .pa = code },
        .{ .va = user_code_va + page_size, .kind = .user_data },
    });
    try t.expect(branch.complete());
    try t.expectEqual(@as(usize, 3), branch.frame_count); // tabla, datos y pila
    try t.expectEqual(@as(usize, 1), branch.borrowed);
    try t.expect(branch.mappings[0].borrowed and !branch.mappings[1].borrowed and !branch.mappings[2].borrowed);
    try t.expectEqual(@as(?u64, code + 5), branch.paFor(user_code_va + 5));
    const leaf = storage.table(branch.frames[0])[index(user_code_va, 12)];
    try t.expectEqual(try descriptor(code, .page, .user_code), leaf);
    // Fake solo conoce sus tablas: tocar la página prestada se saldría de ellas.
    branch.destroy(&storage);
    try t.expectEqual(@as(usize, 0), storage.count);
    try t.expect(!branch.complete());
    for ([_]PageSpec{
        .{ .va = user_code_va, .kind = .user_data, .pa = code },
        .{ .va = user_code_va, .kind = .user_code, .pa = code + 8 },
    }) |bad| {
        if (ProcessBranch.create(&storage, &.{bad})) |_| return error.TestUnexpectedResult else |_| {}
        try t.expectEqual(@as(usize, 0), storage.count);
    }
}

test "proceso: rollback de todas las reservas y conflicto de hojas" {
    const t = @import("std").testing;
    const specs = [_]PageSpec{
        .{ .va = user_code_va, .kind = .user_code },
        .{ .va = user_code_va + page_size, .kind = .user_data },
    };
    for (0..4) |limit| {
        var storage: Fake = .{ .limit = limit };
        try t.expectError(error.OutOfMemory, ProcessBranch.create(&storage, &specs));
        try t.expectEqual(@as(usize, 0), storage.count);
    }
    var storage: Fake = .{};
    try t.expectError(error.MappingConflict, ProcessBranch.create(&storage, &.{specs[0], specs[0]}));
    try t.expectEqual(@as(usize, 0), storage.count);
    try t.expectError(error.InvalidProcessPage, ProcessBranch.create(&storage, &.{.{ .va = process_guard_va, .kind = .user_data }}));
    try t.expectEqual(@as(usize, 0), storage.count);
}

test "ventana EL0: raíz corta en L2, separada del kernel y entre procesos" {
    const t = @import("std").testing;
    try t.expectEqual(@as(u64, 0xffff_ffff_fe00_0000), window_base);
    try t.expectEqual(@as(usize, 128), @sizeOf(WindowRoot));
    try t.expectEqual(@as(usize, 128), @alignOf(WindowRoot)); // BADDR exige el tamaño de la raíz
    try t.expectEqual(@as(u64, 32), tcr & 0x3f);
    try t.expectEqual(@as(u64, 39), tcr >> 16 & 0x3f); // máximo de T1SZ sin FEAT_TTST
    try t.expectEqual(@as(u64, 1), tcr >> 22 & 3); // A1=1 y EPD1=0
    try t.expect(process_stack_top < window_base + block_size); // guardia superior en el mismo L3
    var storage: Fake = .{};
    var kernel: Builder = .{};
    try kernel.init(&storage);
    try kernel.map(&storage, 0x40000000, 0x40000000, .page, .data);
    try t.expectError(error.InvalidVirtualAddress, kernel.map(&storage, window_base, 0x40000000, .page, .data));
    var branches: [2]ProcessBranch = undefined;
    var roots: [2]WindowRoot = .{ .{}, .{} };
    for (&branches, &roots) |*branch, *root| {
        try branch.createInto(&storage, &.{.{ .va = user_code_va, .kind = .user_code, .pa = 0x40100000 }});
        root.entries[0] = branch.rootEntry();
    }
    const stacks = [_]u64{ branches[0].paFor(process_stack_va).?, branches[1].paFor(process_stack_va).? };
    try t.expect(stacks[0] != stacks[1]);
    for (&roots, 0..) |*root, i| {
        try t.expect(root.matchesPage(&storage, process_stack_va, stacks[i], .user_data));
        try t.expect(!root.matchesPage(&storage, process_stack_va, stacks[1 - i], .user_data));
        try t.expect(!root.matchesPage(&storage, process_stack_va, stacks[i], .user_rodata));
        try t.expect(!root.matchesPage(&storage, process_stack_va + block_size, stacks[i], .user_data));
        try t.expect(!root.matchesPage(&storage, process_stack_va - window_base, stacks[i], .user_data));
        try t.expect(!root.matchesPage(&storage, 0x40000000, 0x40000000, .data));
        try t.expect(!kernel.matchesPage(&storage, process_stack_va, stacks[i], .user_data));
    }
    // Un bloque nunca vale como hoja de EL0.
    roots[0].entries[1] = 0x40200000 | 1;
    try t.expect(!roots[0].matchesPage(&storage, window_base + block_size, 0x40200000, .user_data));
}

test "todo marco sucio se limpia al entregarlo" {
    const t = @import("std").testing;
    var storage: Fake = .{};
    @memset(@as([*]u8, @ptrCast(&storage.tables))[0..@sizeOf(@TypeOf(storage.tables))], 0xa5);
    var process = try ProcessBranch.create(&storage, &.{
        .{ .va = user_code_va, .kind = .user_code },
        .{ .va = user_code_va + page_size, .kind = .user_data },
    });
    for (process.mappings[0..process.count]) |mapping|
        for (storage.table(mapping.pa)) |word| try t.expectEqual(@as(u64, 0), word);
    // La tabla: solo las entradas que se acaban de escribir.
    var used: usize = 0;
    for (storage.table(process.frames[0])) |entry| used += @intFromBool(entry != 0);
    try t.expectEqual(process.count, used);
    process.destroy(&storage);
    @memset(@as([*]u8, @ptrCast(&storage.tables))[0..@sizeOf(@TypeOf(storage.tables))], 0xa5);
    var user = try UserBranch.create(&storage, 0x40100000);
    defer user.destroy(&storage);
    for ([_]u64{ user.dataPA(), user.stackPA() }) |pa|
        for (storage.table(pa)) |word| try t.expectEqual(@as(u64, 0), word);
}
