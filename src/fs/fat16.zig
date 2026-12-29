//! Subconjunto FAT16 superfloppy, sector/cluster 512 B, raíz plana 8.3.
//! Analizar todas las entradas usadas y cadenas antes de permitir I/O de fichero.
const std = @import("std");
const eql = @import("names.zig").eql;
pub const Sector = [512]u8;
pub const max_files = 8;
pub const max_clusters = 128;
pub const max_file_bytes = max_clusters * 512;
/// Un archivo se guarda como tramos contiguos, no como lista de clústeres.
pub const max_extents = 8;

fn le16(s: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, s[off..][0..2], .little);
}
fn le32(s: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, s[off..][0..4], .little);
}
fn end(c: u16) bool {
    return c >= 0xfff8;
}
pub const Geometry = struct {
    total: u32,
    fat_size: u32,
    root_start: u32,
    root_sectors: u32,
    data_start: u32,
    clusters: u32,
    pub fn parse(b: *const Sector, capacity: u64) !Geometry {
        if (b[510] != 0x55 or b[511] != 0xaa or
            !((b[0] == 0xeb and b[2] == 0x90) or b[0] == 0xe9) or
            le16(b, 11) != 512 or b[13] != 1 or le16(b, 14) != 1 or b[16] != 2 or
            b[21] != 0xf8 or le32(b, 28) != 0 or b[38] != 0x29)
            return error.UnsupportedBpb;
        const root = le16(b, 17);
        const fat: u32 = le16(b, 22);
        const small = le16(b, 19);
        const large = le32(b, 32);
        if (root < 16 or root > 64 or root % 16 != 0 or fat == 0 or fat > 256 or
            (small == 0) == (large == 0)) return error.UnsupportedBpb;
        const total: u32 = if (small != 0) small else large;
        const root_start = 1 + 2 * fat;
        const root_sectors = @as(u32, root) / 16;
        const data_start = root_start + root_sectors;
        if (total > capacity or total <= data_start) return error.VolumeBounds;
        const clusters = total - data_start;
        // FAT16 por recuento real, no por una etiqueta. Evitar ID reservados.
        if (clusters < 4085 or clusters > 65518 or (clusters + 2) * 2 > fat * 512)
            return error.NotFat16;
        return .{ .total = total, .fat_size = fat, .root_start = root_start, .root_sectors = root_sectors, .data_start = data_start, .clusters = clusters };
    }
    pub fn validCluster(g: Geometry, c: u16) bool {
        return c >= 2 and @as(u32, c) < g.clusters + 2 and c < 0xfff0;
    }
    pub fn sector(g: Geometry, c: u16) !u32 {
        if (!g.validCluster(c)) return error.InvalidCluster;
        return g.data_start + @as(u32, c) - 2;
    }
};
pub const Extent = struct {
    start: u16,
    len: u16,
    /// Clúster siguiente al tramo; cabe en u16 porque los válidos son < 0xfff0.
    fn next(e: Extent) u16 {
        return e.start + e.len;
    }
    fn overlaps(a: Extent, b: Extent) bool {
        return a.start < b.next() and b.start < a.next();
    }
};
pub const File = struct {
    name: [12]u8 = undefined,
    len: u8 = 0,
    readonly: bool = false,
    count: u8 = 0,
    size: u32 = 0,
    extents: [max_extents]Extent = undefined,
    pub fn clusters(f: *const File) usize {
        return (@as(usize, f.size) + 511) / 512;
    }
    /// Lo que queda contiguo desde el clúster `index` del archivo.
    pub fn runAt(f: *const File, index: usize) !Extent {
        var left = index;
        for (f.extents[0..f.count]) |e| {
            if (left < e.len) return .{ .start = e.start + @as(u16, @intCast(left)), .len = e.len - @as(u16, @intCast(left)) };
            left -= e.len;
        }
        return error.Corrupt;
    }
    pub fn filename(f: *const File) []const u8 {
        return f.name[0..f.len];
    }
};
fn validChar(c: u8) bool {
    return (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '-';
}
fn lower(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}
fn decodeName(f: *File, raw: []const u8) !void {
    var base: usize = 8;
    var ext: usize = 3;
    while (base > 0 and raw[base - 1] == ' ') base -= 1;
    while (ext > 0 and raw[8 + ext - 1] == ' ') ext -= 1;
    if (base == 0) return error.InvalidName;
    f.len = 0;
    for (raw[0..base]) |c| {
        if (!validChar(c)) return error.InvalidName;
        f.name[f.len] = lower(c);
        f.len += 1;
    }
    if (ext != 0) {
        f.name[f.len] = '.';
        f.len += 1;
        for (raw[8..8+ext]) |c| {
            if (!validChar(c)) return error.InvalidName;
            f.name[f.len] = lower(c);
            f.len += 1;
        }
    }
}
// Ventana de un sector por espejo: cada entrada utilizada sigue comprobando
// ambas FAT. La ventana vive solo durante el montaje exclusivo.
fn FatWindow(comptime cached: bool) type {
    return struct {
        index: ?u32 = null,
        first: Sector = undefined,
        second: Sector = undefined,
        fn entry(w: *@This(), g: Geometry, device: anytype, cluster: u16) !u16 {
            const offset = @as(u32, cluster) * 2;
            const index = offset / 512;
            if (index >= g.fat_size) return error.FatBounds;
            if (!cached or w.index != index) {
                w.index = null;
                try device.readSector(1 + index, &w.first);
                try device.readSector(1 + g.fat_size + index, &w.second);
                w.index = index; // no publicar una lectura incompleta
            }
            const value = le16(&w.first, offset % 512);
            if (value != le16(&w.second, offset % 512)) return error.FatMirror;
            return value;
        }
    };
}
pub const Volume = struct {
    geometry: Geometry = undefined,
    files: [max_files]File = undefined,
    count: usize = 0,
    /// Ningún clúster puede pertenecer dos veces a un archivo ni a dos archivos.
    fn shared(v: *const Volume, f: *const File) bool {
        const mine = f.extents[0..f.count];
        for (mine, 0..) |e, i| {
            for (mine[0..i]) |other| if (e.overlaps(other)) return true;
            for (v.files[0..v.count]) |*file| {
                for (file.extents[0..file.count]) |other| if (e.overlaps(other)) return true;
            }
        }
        return false;
    }
    fn entry(v: *Volume, device: anytype, raw: []const u8, window: anytype) !void {
        const attributes = raw[11];
        if (attributes == 8) {
            if (le16(raw,20) != 0 or le16(raw,26) != 0 or le32(raw,28) != 0) return error.UnsupportedEntry;
            return; // etiqueta de volumen, no cadena
        }
        if (attributes & ~@as(u8, 0x21) != 0 or le16(raw, 20) != 0) return error.UnsupportedEntry;
        if (v.count == max_files) return error.TooManyFiles;
        const f = &v.files[v.count];
        f.* = .{};
        try decodeName(f, raw[0..11]);
        for (v.files[0..v.count]) |*other| {
            if (eql(f.filename(), other.filename())) return error.DuplicateName;
        }
        f.readonly = attributes & 1 != 0;
        f.size = le32(raw, 28);
        if (f.size > max_file_bytes) return error.FileTooLarge;
        var c = le16(raw, 26);
        const required = f.clusters();
        if (required == 0 and c != 0) return error.EmptyCluster;
        // Acotado por el tamaño declarado: un ciclo no puede prolongarlo.
        for (0..required) |i| {
            if (!v.geometry.validCluster(c)) return error.InvalidChain;
            if (f.count != 0 and c == f.extents[f.count - 1].next()) {
                f.extents[f.count - 1].len += 1;
            } else {
                if (f.count == max_extents) return error.TooFragmented;
                f.extents[f.count] = .{ .start = c, .len = 1 };
                f.count += 1;
            }
            c = try window.entry(v.geometry, device, c);
            if (end(c) != (i + 1 == required)) return error.InvalidChain;
        }
        if (v.shared(f)) return error.InvalidChain;
        v.count += 1;
    }
    pub fn mount(v: *Volume, device: anytype) !void {
        return v.mountConfigured(device, true);
    }
    pub fn mountConfigured(v: *Volume, device: anytype, comptime cached: bool) !void {
        v.count = 0;
        errdefer v.count = 0;
        var window: FatWindow(cached) = .{};
        var root: Sector = undefined;
        try device.readSector(0, &window.first);
        v.geometry = try Geometry.parse(&window.first, device.capacity);
        if (try window.entry(v.geometry, device, 0) != 0xfff8 or
            !end(try window.entry(v.geometry, device, 1))) return error.FatReserved;
        for (0..v.geometry.root_sectors) |i| {
            try device.readSector(v.geometry.root_start+i, &root);
            for (0..16) |j| {
                const raw = root[j*32..][0..32];
                if (raw[0] == 0) return;
                if (raw[0] == 0xe5) continue;
                try v.entry(device, raw, &window);
            }
        }
    }
    pub fn find(v: *const Volume, path: []const u8) !usize {
        if (path.len == 1 and path[0] == '/') return error.IsDirectory;
        if (path.len < 2 or path.len > 13 or path[0] != '/') return error.Invalid;
        var name: [12]u8 = undefined;
        for (path[1..], 0..) |c,i| name[i] = lower(c);
        for (v.files[0..v.count], 0..) |*f,i| {
            if (eql(f.filename(), name[0..path.len-1])) return i;
        }
        return error.NoEntry;
    }
};
