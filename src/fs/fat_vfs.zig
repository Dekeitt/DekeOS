//! Adaptador FAT16 de la ABI VFS existente: offsets por handle y lectura peek/commit.
//! Solo escribir dentro del tamaño de un archivo ya asignado de un cluster.
const fat = @import("fat16.zig");
const std = @import("std");
const Handle = struct { file: ?usize = null, flags: u8 = 0, offset: usize = 0 };
pub const Table = struct {
    handles: [4]Handle = [_]Handle{.{}} ** 4,
    fn get(t: *Table, fd: u64) !*Handle {
        if (fd < 3 or fd >= 7) return error.BadFd;
        const h = &t.handles[@intCast(fd-3)];
        if (h.file == null) return error.BadFd;
        return h;
    }
    pub fn close(t: *Table, fd: u64) !void {
        (try t.get(fd)).* = .{};
    }
    pub fn closeAll(t: *Table) usize {
        var count: usize = 0;
        for (&t.handles) |*h| {
            if (h.file != null) count += 1;
            h.* = .{};
        }
        return count;
    }
};
pub fn Store(comptime Device: type) type {
    return StoreConfigured(Device, true);
}
// La variante sin caché se usa únicamente en el benchmark A/B.
pub fn StoreConfigured(comptime Device: type, comptime cached: bool) type {
    return struct {
        const Self = @This();
        device: *Device,
        vol: fat.Volume = .{},
        scratch: fat.Sector = undefined,
        read_buffer: [256]u8 = undefined,
        pub fn mount(s: *Self) !void {
            try s.vol.mountConfigured(s.device, cached);
        }
        pub fn nameAt(s: *const Self, ordinal: u64) ?[]const u8 {
            if (ordinal >= s.vol.count) return null;
            return s.vol.files[@intCast(ordinal)].filename();
        }
        pub fn open(s: *Self, t: *Table, path: []const u8, flags: u64) !u64 {
            const idx = try s.vol.find(path);
            if (flags == 0 or flags & ~@as(u64, 15) != 0) return error.Invalid;
            if (flags & 12 != 0) return error.AccessDenied; // no crear/truncar
            const f = &s.vol.files[idx];
            if (flags & 2 != 0 and (s.device.read_only or f.readonly or f.clusters() != 1)) return error.AccessDenied;
            for (&t.handles, 0..) |*h,i| {
                if (h.file == null) {
                    h.* = .{ .file = idx, .flags = @intCast(flags) };
                    return i+3;
                }
            }
            return error.TooManyFiles;
        }
        pub fn peekRead(s: *Self, t: *Table, fd: u64, requested: usize) ![]const u8 {
            const h = try t.get(fd);
            if (h.flags & 1 == 0) return error.AccessDenied;
            if (requested > s.read_buffer.len) return error.Invalid;
            const f = &s.vol.files[h.file.?];
            if (h.offset > f.size) return error.Corrupt;
            const length = @min(requested, f.size-h.offset);
            var pos: usize = 0;
            while (pos < length) {
                const off = h.offset+pos;
                const run = try f.runAt(off/512);
                const lba = try s.vol.geometry.sector(run.start);
                const sector = if (cached)
                    try s.device.view(lba, @min(run.len, Device.run_limit))
                else blk: {
                    try s.device.readSector(lba, &s.scratch);
                    break :blk &s.scratch;
                };
                const n = @min(length-pos, 512-off%512);
                @memcpy(s.read_buffer[pos..][0..n], sector[off%512..][0..n]);
                pos += n;
            }
            return s.read_buffer[0..length];
        }
        pub fn commitRead(_: *Self, t: *Table, fd: u64, n: usize) void {
            (t.get(fd) catch unreachable).offset += n;
        }
        pub fn checkWrite(s: *Self, t: *Table, fd: u64) !void {
            const h = try t.get(fd);
            const f = &s.vol.files[h.file.?];
            if (s.device.read_only or h.flags & 2 == 0 or f.readonly or f.clusters() != 1)
                return error.AccessDenied;
        }
        pub fn write(s: *Self, t: *Table, fd: u64, bytes: []const u8) !usize {
            try s.checkWrite(t, fd);
            const h = try t.get(fd);
            const f = &s.vol.files[h.file.?];
            if (h.offset > f.size or bytes.len > f.size-h.offset) return error.NoSpace;
            if (bytes.len == 0) return 0;
            const lba = try s.vol.geometry.sector(f.extents[0].start);
            // RMW siempre fresco. El dispositivo olvida lo que leyó por adelantado
            // en cada petición, también si falla: no se devuelven bytes antiguos.
            try s.device.readSector(lba, &s.scratch);
            @memcpy(s.scratch[h.offset..][0..bytes.len], bytes);
            try s.device.writeSector(lba, &s.scratch);
            try s.device.flush();
            h.offset += bytes.len;
            return bytes.len;
        }
    };
}
