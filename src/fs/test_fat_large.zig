//! Volumen completo en el heap: archivos grandes, tramos y lecturas agrupadas.
const std = @import("std");
const fat = @import("fat16.zig");
const vfs = @import("fat_vfs.zig");
const t = std.testing;
const Sector = fat.Sector;
const total = 8192;
const data_start = 69;

const Disk = struct {
    sectors: []Sector,
    capacity: u64 = total,
    read_only: bool = false,
    reads: usize = 0,
    fail_at: usize = std.math.maxInt(usize),
    page: [run_limit]Sector = undefined,
    held_lba: u64 = 0,
    held: u32 = 0,
    pub const run_limit = 7;

    fn init() !Disk {
        const d = Disk{ .sectors = try t.allocator.alloc(Sector, total) };
        @memset(std.mem.sliceAsBytes(d.sectors), 0);
        const b = &d.sectors[0];
        b[0..3].* = .{ 0xeb, 0x3c, 0x90 };
        for ([_][2]u16{ .{ 11, 512 }, .{ 14, 1 }, .{ 17, 64 }, .{ 19, total }, .{ 22, 32 }, .{ 510, 0xaa55 } }) |p| put(b, p[0], p[1]);
        b[13] = 1;
        b[16] = 2;
        b[21] = 0xf8;
        b[38] = 0x29;
        d.link(0, 0xfff8);
        d.link(1, 0xffff);
        return d;
    }
    fn deinit(d: *Disk) void {
        t.allocator.free(d.sectors);
    }
    fn put(s: *Sector, offset: usize, value: u16) void {
        std.mem.writeInt(u16, s[offset..][0..2], value, .little);
    }
    fn link(d: *const Disk, c: u16, value: u16) void {
        for ([_]usize{ 1, 33 }) |first| put(&d.sectors[first + c / 256], @as(usize, c % 256) * 2, value);
    }
    fn byte(name: u8, i: usize) u8 {
        return @truncate(name +% i *% 31 +% i / 509);
    }
    /// Archivo `name` con los clústeres dados y contenido dependiente de la posición.
    fn add(d: *const Disk, slot: usize, name: u8, size: u32, chain: []const u16) void {
        const e = d.sectors[65 + slot / 16][slot % 16 * 32 ..][0..32];
        @memset(e, 0);
        e[0..11].* = "?       BIN".*;
        e[0] = name;
        e[11] = 0x20;
        std.mem.writeInt(u16, e[26..28], chain[0], .little);
        std.mem.writeInt(u32, e[28..32], size, .little);
        for (chain, 0..) |c, i| {
            d.link(c, if (i + 1 == chain.len) 0xffff else chain[i + 1]);
            for (&d.sectors[data_start + @as(usize, c) - 2], 0..) |*b, j| b.* = byte(name, i * 512 + j);
        }
    }
    fn forget(d: *Disk) !void {
        d.held = 0;
        @memset(std.mem.asBytes(&d.page), 0xdd);
        if (d.reads == d.fail_at) return error.BlockIo;
        d.reads += 1;
    }
    pub fn readSector(d: *Disk, lba: u64, dest: *Sector) !void {
        if (lba >= d.capacity) return error.OutOfRange;
        try d.forget();
        dest.* = d.sectors[@intCast(lba)];
    }
    pub fn view(d: *Disk, lba: u64, sectors: u32) !*const Sector {
        if (lba < d.held_lba or lba - d.held_lba >= d.held) {
            if (sectors == 0 or sectors > run_limit or lba >= d.capacity or sectors > d.capacity - lba) return error.OutOfRange;
            try d.forget();
            @memcpy(d.page[0..sectors], d.sectors[@intCast(lba)..][0..sectors]);
            d.held_lba = lba;
            d.held = sectors;
        }
        return &d.page[@intCast(lba - d.held_lba)];
    }
    pub fn writeSector(_: *Disk, _: u64, _: *const Sector) !void {
        return error.AccessDenied;
    }
    pub fn flush(_: *Disk) !void {
        return error.AccessDenied;
    }
};
const Store = vfs.Store(Disk);

fn sequence(comptime n: usize, first: u16, step: u16) [n]u16 {
    var chain: [n]u16 = undefined;
    for (&chain, 0..) |*c, i| c.* = first + @as(u16, @intCast(i)) * step;
    return chain;
}
fn readAll(store: *Store, path: []const u8, chunk: usize) !usize {
    var table: vfs.Table = .{};
    const fd = try store.open(&table, path, 1);
    var pos: usize = 0;
    while (true) {
        const bytes = try store.peekRead(&table, fd, chunk);
        if (bytes.len == 0) return pos;
        for (bytes, pos..) |b, i| try t.expectEqual(Disk.byte(path[1], i), b);
        store.commitRead(&table, fd, bytes.len);
        pos += bytes.len;
    }
}

test "64 KiB contiguos en 19 peticiones, también con lecturas desalineadas" {
    var disk = try Disk.init();
    defer disk.deinit();
    // Cadena que cruza de sector de FAT (clústeres 200 a 327).
    disk.add(0, 'A', fat.max_file_bytes, &sequence(128, 200, 1));
    var store = Store{ .device = &disk };
    try store.mount();
    try t.expectEqual(@as(u8, 1), store.vol.files[0].count);
    for ([_]usize{ 256, 173, 1 }) |chunk| {
        try store.mount();
        disk.reads = 0;
        try t.expectEqual(@as(usize, fat.max_file_bytes), try readAll(&store, "/A.BIN", chunk));
        try t.expectEqual(@as(usize, 19), disk.reads);
    }
}
test "ocho tramos se aceptan y nueve no; nunca se lee fuera de un tramo" {
    var disk = try Disk.init();
    defer disk.deinit();
    var chain: [27]u16 = undefined;
    for (&chain, 0..) |*c, i| c.* = @intCast(1000 - i / 3 * 10 + i % 3); // de tres en tres, hacia atrás
    disk.add(0, 'A', 24 * 512 - 7, chain[0..24]);
    var store = Store{ .device = &disk };
    try store.mount();
    try t.expectEqual(@as(u8, 8), store.vol.files[0].count);
    disk.reads = 0;
    try t.expectEqual(@as(usize, 24 * 512 - 7), try readAll(&store, "/A.BIN", 256));
    try t.expectEqual(@as(usize, 8), disk.reads);
    disk.add(0, 'A', 25 * 512, chain[0..25]);
    try t.expectError(error.TooFragmented, store.mount());
    try t.expectEqual(@as(usize, 0), store.vol.count);
}
test "ocho clústeres sueltos: todo volumen anterior sigue montando" {
    var disk = try Disk.init();
    defer disk.deinit();
    for (0..8) |i| disk.add(i, @intCast('A' + i), 4096, &sequence(8, @intCast(10 + i), 300));
    var store = Store{ .device = &disk };
    try store.mount();
    try t.expectEqual(@as(usize, 8), store.vol.count);
    for (0..8) |i| try t.expectEqual(@as(usize, 4096), try readAll(&store, &.{ '/', @intCast('A' + i), '.', 'B', 'I', 'N' }, 256));
}
test "tamaño, longitud de cadena, ciclos y solapes entre tramos" {
    var disk = try Disk.init();
    defer disk.deinit();
    var store = Store{ .device = &disk };
    disk.add(0, 'A', fat.max_file_bytes + 1, &sequence(129, 200, 1));
    try t.expectError(error.FileTooLarge, store.mount());
    disk.add(0, 'A', fat.max_file_bytes, &sequence(128, 200, 1));
    try store.mount();
    disk.link(327, 328); // más larga que el tamaño
    try t.expectError(error.InvalidChain, store.mount());
    disk.link(327, 0xffff);
    disk.link(260, 0xffff); // más corta
    try t.expectError(error.InvalidChain, store.mount());
    disk.link(260, 200); // ciclo
    try t.expectError(error.InvalidChain, store.mount());
    disk.link(260, 261);
    // Otro archivo entra por la mitad, por el último clúster o justo detrás.
    disk.add(1, 'B', 512, &.{400});
    for ([_]struct { u16, u32, bool }{ .{ 264, 64 * 512, false }, .{ 327, 512, false }, .{ 328, 512, true } }) |case| {
        const e = disk.sectors[65][32..64];
        std.mem.writeInt(u16, e[26..28], case[0], .little);
        std.mem.writeInt(u32, e[28..32], case[1], .little);
        if (case[2]) disk.link(case[0], 0xffff);
        if (case[2]) try store.mount() else try t.expectError(error.InvalidChain, store.mount());
    }
}
test "último sector del volumen: la lectura agrupada no pasa del final" {
    var disk = try Disk.init();
    defer disk.deinit();
    const last: u16 = total - data_start + 1;
    disk.add(0, 'A', 3 * 512, &.{ last - 2, last - 1, last });
    var store = Store{ .device = &disk };
    try store.mount();
    try t.expectEqual(@as(usize, 3 * 512), try readAll(&store, "/A.BIN", 256));
}
test "una lectura fallida no avanza ni deja datos servibles" {
    var disk = try Disk.init();
    defer disk.deinit();
    disk.add(0, 'A', 14 * 512, &sequence(14, 20, 1));
    var store = Store{ .device = &disk };
    try store.mount();
    var table: vfs.Table = .{};
    const fd = try store.open(&table, "/a.bin", 1);
    disk.fail_at = disk.reads + 1;
    while (true) {
        const bytes = store.peekRead(&table, fd, 256) catch |err| {
            try t.expectEqual(error.BlockIo, err);
            break;
        };
        store.commitRead(&table, fd, bytes.len);
    }
    try t.expectEqual(@as(usize, 7 * 512), table.handles[0].offset);
    try t.expectError(error.BlockIo, store.peekRead(&table, fd, 256));
    disk.fail_at = std.math.maxInt(usize);
    const again = try store.peekRead(&table, fd, 1);
    try t.expectEqual(Disk.byte('A', 7 * 512), again[0]);
}
