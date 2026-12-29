//! VFS temporal de raíz plana. Sin heap, PMM, punteros de usuario ni MMIO.
const std = @import("std");
const eql = @import("names.zig").eql;

pub const max_files = 4;
pub const max_file_bytes = 512;
pub const max_name = 31;
pub const max_path = max_name + 1;
pub const max_fds = 4;
pub const first_fd: u64 = 3;
pub const read_flag: u64 = 1;
pub const write_flag: u64 = 2;
pub const create_flag: u64 = 4;
pub const truncate_flag: u64 = 8;
pub const welcome = "NanoOS RAM disk\n";
pub const Error = error{
    BadFd, AccessDenied, NoEntry, NoSpace, TooManyFiles, NameTooLong,
    IsDirectory, Invalid, Corrupt,
};

const Node = struct {
    used: bool = false,
    readonly: bool = false,
    name_len: u8 = 0,
    size: u16 = 0,
    name: [max_name]u8 = undefined,
    data: [max_file_bytes]u8 = undefined,
};

const Handle = struct {
    node: ?u8 = null,
    access: u8 = 0,
    offset: u16 = 0,
};

/// La tabla pertenece al contexto EL0, nunca es un puntero entregado al usuario.
pub const Table = struct {
    handles: [max_fds]Handle = [_]Handle{.{}} ** max_fds,

    fn index(fd: u64) Error!usize {
        if (fd < first_fd or fd >= first_fd + max_fds) return error.BadFd;
        return @intCast(fd - first_fd);
    }

    fn get(self: *Table, fd: u64) Error!*Handle {
        const handle = &self.handles[try index(fd)];
        if (handle.node == null) return error.BadFd;
        return handle;
    }

    fn available(self: *const Table) Error!usize {
        for (self.handles, 0..) |handle, i| {
            if (handle.node == null) return i;
        }
        return error.TooManyFiles;
    }

    pub fn close(self: *Table, fd: u64) Error!void {
        const handle = try self.get(fd);
        handle.* = .{};
    }

    pub fn count(self: *const Table) usize {
        var n: usize = 0;
        for (self.handles) |handle| {
            if (handle.node != null) n += 1;
        }
        return n;
    }

    pub fn closeAll(self: *Table) usize {
        const n = self.count();
        self.* = .{};
        return n;
    }
};

fn validatePath(path: []const u8) Error![]const u8 {
    if (path.len > max_path) return error.NameTooLong;
    if (path.len == 0 or path[0] != '/') return error.Invalid;
    if (path.len == 1) return error.IsDirectory;
    const name = path[1..];
    if (eql(name, ".") or eql(name, "..")) return error.Invalid;
    for (name) |c| {
        if (!((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or
            (c >= '0' and c <= '9') or c == '_' or c == '-' or c == '.'))
            return error.Invalid;
    }
    return name;
}

fn validateFlags(flags: u64) Error!void {
    const access = flags & (read_flag | write_flag);
    if (flags & ~@as(u64, 15) != 0 or access == 0 or
        (flags & (create_flag | truncate_flag) != 0 and flags & write_flag == 0))
        return error.Invalid;
}

pub const Store = struct {
    nodes: [max_files]Node = undefined,

    /// Inicialización in situ: no copiar el disco entero en la pila EL1.
    pub fn init(self: *Store) void {
        for (&self.nodes) |*node| {
            node.used = false;
            node.readonly = false;
            node.name_len = 0;
            node.size = 0;
            @memset(&node.name, 0);
            @memset(&node.data, 0);
        }
        self.makeNode(0, "welcome.txt");
        const seed = &self.nodes[0];
        seed.readonly = true;
        seed.size = welcome.len;
        @memcpy(seed.data[0..welcome.len], welcome);
    }

    fn makeNode(self: *Store, i: usize, name: []const u8) void {
        const node = &self.nodes[i];
        node.used = true;
        node.readonly = false;
        node.name_len = @intCast(name.len);
        node.size = 0;
        @memset(&node.name, 0);
        @memcpy(node.name[0..name.len], name);
        @memset(&node.data, 0);
    }

    fn lookup(self: *const Store, name: []const u8) ?usize {
        for (&self.nodes, 0..) |*node, i| {
            if (node.used and eql(node.name[0..node.name_len], name)) return i;
        }
        return null;
    }

    fn vacancy(self: *const Store) Error!usize {
        for (&self.nodes, 0..) |*node, i| {
            if (!node.used) return i;
        }
        return error.NoSpace;
    }

    /// Índice ordinal; no hay borrado ni huecos en la raíz.
    pub fn nameAt(self: *const Store, index: u64) ?[]const u8 {
        if (index >= max_files) return null;
        const node = &self.nodes[@intCast(index)];
        if (!node.used) return null;
        return node.name[0..node.name_len];
    }

    pub fn count(self: *const Store) usize {
        var n: usize = 0;
        for (&self.nodes) |*node| {
            if (node.used) n += 1;
        }
        return n;
    }

    /// Solo diagnóstico interno/pruebas. No expone punteros a EL0.
    pub fn contents(self: *const Store, path: []const u8) Error![]const u8 {
        const i = self.lookup(try validatePath(path)) orelse return error.NoEntry;
        const node = &self.nodes[i];
        return node.data[0..node.size];
    }

    /// Validar todo antes de crear/truncar; tabla llena no altera ficheros.
    pub fn open(self: *Store, table: *Table, path: []const u8, flags: u64) Error!u64 {
        try validateFlags(flags);
        const name = try validatePath(path);
        const existing = self.lookup(name);
        const i = existing orelse blk: {
            if (flags & create_flag == 0) return error.NoEntry;
            break :blk try self.vacancy();
        };
        if (existing != null and self.nodes[i].readonly and flags & write_flag != 0)
            return error.AccessDenied;
        const slot = try table.available();
        if (existing == null) self.makeNode(i, name);
        const node = &self.nodes[i];
        if (flags & truncate_flag != 0) {
            // Si otro handle abierto excede el nuevo tamaño, su posición
            // sigue independiente; leer devuelve EOF, escribir sin huecos.
            @memset(&node.data, 0);
            node.size = 0;
        }
        table.handles[slot] = .{ .node = @intCast(i), .access = @intCast(flags & 3) };
        return first_fd + slot;
    }

    fn checked(self: *const Store, table: *Table, fd: u64, required: u64) Error!*Handle {
        const handle = try table.get(fd);
        const i = handle.node.?;
        if (i >= max_files or !self.nodes[i].used) return error.Corrupt;
        if (handle.access & required == 0) return error.BadFd;
        if (required == write_flag and self.nodes[i].readonly) return error.AccessDenied;
        return handle;
    }

    pub fn checkWrite(self: *const Store, table: *Table, fd: u64) Error!void {
        _ = try self.checked(table, fd, write_flag);
    }

    /// No modifica posición. El despachador copia al usuario y solo entonces
    /// confirma los bytes. Una IRQ no puede cambiar la tabla ni el disco.
    pub fn close(_: *const Store, table: *Table, fd: u64) Error!void {
        return table.close(fd);
    }
    pub fn peekRead(self: *const Store, table: *Table, fd: u64, length: usize) Error![]const u8 {
        const handle = try self.checked(table, fd, read_flag);
        const node = &self.nodes[handle.node.?];
        const start = @min(handle.offset, node.size);
        const n = @min(length, node.size - start);
        return node.data[start..][0..n];
    }

    pub fn commitRead(self: *const Store, table: *Table, fd: u64, length: usize) void {
        if (length == 0) return;
        const available = self.peekRead(table, fd, length) catch unreachable;
        if (available.len != length) unreachable;
        const handle = table.get(fd) catch unreachable;
        handle.offset += @intCast(length);
    }

    /// Escritura atómica respecto a capacidad: no devuelve un prefijo.
    /// No hay seek ni archivos dispersos. Si otro handle truncó el archivo,
    /// offset más allá de EOF se rechaza sin modificarlo (salvo longitud 0).
    pub fn write(self: *Store, table: *Table, fd: u64, bytes: []const u8) Error!usize {
        const handle = try self.checked(table, fd, write_flag);
        const node = &self.nodes[handle.node.?];
        if (bytes.len == 0) return 0;
        if (handle.offset > node.size) return error.Invalid;
        if (bytes.len > max_file_bytes - handle.offset) return error.NoSpace;
        const end = @as(usize, handle.offset) + bytes.len;
        @memcpy(node.data[handle.offset..end], bytes);
        node.size = @intCast(@max(node.size, end));
        handle.offset = @intCast(end);
        return bytes.len;
    }
};

test "rutas estrictas, permisos y flags completos" {
    const t = std.testing;
    var disk: Store = undefined;
    disk.init();
    var table: Table = .{};
    try t.expectEqual(@as(usize, 1), disk.count());
    try t.expectEqualStrings(welcome, try disk.contents("/welcome.txt"));
    for ([_][]const u8{ "", "welcome.txt", "//a", "/a/b", "/.", "/..", "/a\x00b", "/a b" }) |path|
        try t.expectError(error.Invalid, disk.open(&table, path, read_flag));
    try t.expectError(error.IsDirectory, disk.open(&table, "/", read_flag));
    try t.expectError(error.NameTooLong, disk.open(&table, "/abcdefghijklmnopqrstuvwxyz123456", read_flag));
    try t.expectError(error.NoEntry, disk.open(&table, "/missing", read_flag));
    try t.expectError(error.AccessDenied, disk.open(&table, "/welcome.txt", write_flag));
    for ([_]u64{ 0, create_flag, read_flag | truncate_flag, read_flag | (1 << 40) }) |flags|
        try t.expectError(error.Invalid, disk.open(&table, "/welcome.txt", flags));
    try t.expectEqual(@as(usize, 0), table.count());
}

test "crear, escribir, sobrescribir, reopen, EOF, cursor independiente" {
    const t = std.testing;
    var disk: Store = undefined;
    disk.init();
    var a: Table = .{};
    var b: Table = .{};
    const fd = try disk.open(&a, "/note", read_flag | write_flag | create_flag);
    try t.expectEqual(first_fd, fd);
    try t.expectEqual(@as(usize, 5), try disk.write(&a, fd, "hello"));
    const other_fd = try disk.open(&b, "/note", read_flag | write_flag);
    try t.expectEqualStrings("he", try disk.peekRead(&b, other_fd, 2));
    // Peek no avanzó.
    try t.expectEqualStrings("he", try disk.peekRead(&b, other_fd, 2));
    disk.commitRead(&b, other_fd, 2);
    try t.expectEqual(@as(usize, 1), try disk.write(&b, other_fd, "X"));
    try t.expectEqualStrings("heXlo", try disk.contents("/note"));
    try t.expectEqualStrings("lo", try disk.peekRead(&b, other_fd, 100));
    disk.commitRead(&b, other_fd, 2);
    try t.expectEqual(@as(usize, 0), (try disk.peekRead(&b, other_fd, 1)).len);
    try a.close(fd);
    try t.expectError(error.BadFd, disk.peekRead(&a, fd, 1));
    try t.expectEqual(@as(usize, 1), b.closeAll());
    try t.expectEqual(@as(usize, 0), b.count());
    const reopened = try disk.open(&a, "/note", read_flag);
    try t.expectEqualStrings("heXlo", try disk.peekRead(&a, reopened, 5));
    try t.expectError(error.BadFd, disk.write(&a, reopened, "bad"));
    try t.expectError(error.BadFd, a.close((1 << 32) + reopened));
}

test "límite de ficheros y capacidad atómica" {
    const t = std.testing;
    var disk: Store = undefined;
    disk.init();
    var table: Table = .{};
    const fd = try disk.open(&table, "/big", write_flag | create_flag);
    const bytes = [_]u8{0x42} ** max_file_bytes;
    try t.expectEqual(@as(usize, max_file_bytes), try disk.write(&table, fd, &bytes));
    try t.expectError(error.NoSpace, disk.write(&table, fd, "x"));
    try t.expectEqualSlices(u8, &bytes, try disk.contents("/big"));
    try t.expectEqual(@as(usize, 0), try disk.write(&table, fd, ""));
    try table.close(fd);
    for ([_][]const u8{ "/two", "/three" }) |name| {
        const new = try disk.open(&table, name, write_flag | create_flag);
        try table.close(new);
    }
    try t.expectEqual(@as(usize, max_files), disk.count());
    try t.expectError(error.NoSpace, disk.open(&table, "/four", write_flag | create_flag));
}

test "tabla llena no crea ni trunca; EOF con truncado y cierre de todos" {
    const t = std.testing;
    var disk: Store = undefined;
    disk.init();
    var table: Table = .{};
    const fd = try disk.open(&table, "/note", read_flag | write_flag | create_flag);
    _ = try disk.write(&table, fd, "abc");
    for (1..max_fds) |_| _ = try disk.open(&table, "/welcome.txt", read_flag);
    try t.expectError(error.TooManyFiles, disk.open(&table, "/new", write_flag | create_flag));
    try t.expectError(error.TooManyFiles, disk.open(&table, "/note", write_flag | truncate_flag));
    try t.expectError(error.NoEntry, disk.contents("/new"));
    try t.expectEqualStrings("abc", try disk.contents("/note"));
    try t.expectEqual(@as(usize, max_fds), table.closeAll());
    const old = try disk.open(&table, "/note", read_flag | write_flag);
    disk.commitRead(&table, old, 3);
    const trunc = try disk.open(&table, "/note", write_flag | truncate_flag);
    try t.expectEqual(@as(usize, 0), (try disk.peekRead(&table, old, 10)).len);
    try t.expectError(error.Invalid, disk.write(&table, old, "x"));
    _ = try disk.write(&table, trunc, "z");
    try t.expectEqualStrings("z", try disk.contents("/note"));
}
