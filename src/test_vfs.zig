//! Pruebas host del despacho ABI + disco real con memoria EL0 simulada.
const std = @import("std");
const abi = @import("syscall/abi.zig");
const range = @import("syscall/range.zig");
const vfs = @import("fs/vfs.zig");

test {
    _ = range;
    _ = vfs;
    _ = abi;
}

const Fake = struct {
    incoming: []const u8 = "",
    outgoing: [abi.max_write]u8 = [_]u8{0xee} ** abi.max_write,
    copies_out: usize = 0,
    reject_out: bool = false,
    input: []const u8 = "",
    reads: usize = 0,
    pub fn validateToUser(self: *Fake, address: u64, requested: usize) !void {
        if (address != 0x2000 or requested > self.outgoing.len or self.reject_out) return error.Fault;
    }
    pub fn readConsole(self: *Fake, bytes: []u8) usize {
        self.reads += 1;
        const count = @min(bytes.len, self.input.len);
        @memcpy(bytes[0..count], self.input[0..count]);
        self.input = self.input[count..];
        return count;
    }
    pub fn ticks(_: *Fake) u64 {
        return 0;
    }
    pub fn copyFromUser(self: *Fake, address: u64, dest: []u8) !void {
        if (address != 0x1000 or dest.len > self.incoming.len) return error.Fault;
        @memcpy(dest, self.incoming[0..dest.len]);
    }
    pub fn copyToUser(self: *Fake, address: u64, source: []const u8, requested: usize) !void {
        self.copies_out += 1;
        if (address != 0x2000 or requested > self.outgoing.len or self.reject_out) return error.Fault;
        @memcpy(self.outgoing[0..source.len], source);
    }
    pub fn writeConsole(_: *Fake, bytes: []const u8) usize {
        return bytes.len;
    }
};

fn call(number: u64, a: u64, b: u64, c: u64, backend: *Fake, disk: *vfs.Store, table: *vfs.Table) i64 {
    return abi.dispatchFiles(number, .{ a, b, c, 0, 0, 0 }, backend, disk, table).value;
}

test "read EFAULT no modifica buffer ni cursor; EOF no toca puntero" {
    const t = std.testing;
    var disk: vfs.Store = undefined;
    disk.init();
    var table: vfs.Table = .{};
    var fake: Fake = .{ .incoming = "/welcome.txt" };
    try t.expectEqual(@as(i64, 3), call(abi.open_file, 0x1000, fake.incoming.len, vfs.read_flag, &fake, &disk, &table));
    fake.reject_out = true;
    try t.expectEqual(abi.errno.fault, call(abi.read_file, 3, 0x2000, 32, &fake, &disk, &table));
    for (fake.outgoing) |byte| try t.expectEqual(@as(u8, 0xee), byte);
    fake.reject_out = false;
    try t.expectEqual(@as(i64, vfs.welcome.len), call(abi.read_file, 3, 0x2000, 32, &fake, &disk, &table));
    try t.expectEqualStrings(vfs.welcome, fake.outgoing[0..vfs.welcome.len]);
    try t.expectEqual(@as(u8, 0xee), fake.outgoing[vfs.welcome.len]);
    try t.expectEqual(@as(i64, 0), call(abi.read_file, 3, 0, 1, &fake, &disk, &table));
    try t.expectEqual(@as(usize, 2), fake.copies_out);
    try t.expectEqual(@as(i64, 0), call(abi.close_file, 3, 0, 0, &fake, &disk, &table));
    try t.expectEqual(abi.errno.bad_fd, call(abi.read_file, 3, 0, 0, &fake, &disk, &table));
}

test "open EFAULT no crea, write EFAULT no modifica ni avanza, VFS opt-in" {
    const t = std.testing;
    var disk: vfs.Store = undefined;
    disk.init();
    var table: vfs.Table = .{};
    var fake: Fake = .{ .incoming = "/note" };
    try t.expectEqual(abi.errno.no_sys, abi.dispatch(abi.open_file, .{ 0, 0, 0, 0, 0, 0 }, &fake).value);
    try t.expectEqual(abi.errno.fault, call(abi.open_file, 0, 5, vfs.write_flag | vfs.create_flag, &fake, &disk, &table));
    try t.expectError(error.NoEntry, disk.contents("/note"));
    try t.expectEqual(@as(i64, 3), call(abi.open_file, 0x1000, 5, vfs.write_flag | vfs.create_flag, &fake, &disk, &table));
    fake.incoming = "abc";
    try t.expectEqual(abi.errno.fault, call(abi.write, 3, 0, 3, &fake, &disk, &table));
    try t.expectEqualStrings("", try disk.contents("/note"));
    try t.expectEqual(@as(i64, 3), call(abi.write, 3, 0x1000, 3, &fake, &disk, &table));
    try t.expectEqualStrings("abc", try disk.contents("/note"));
    try t.expectEqual(@as(i64, 3), call(abi.write, 1, 0x1000, 3, &fake, &disk, &table));
    try t.expectEqual(@as(usize, 1), table.closeAll());
}

test "shell stdin no consume UART si EFAULT y lista sin cambiar descriptores" {
    const t = std.testing;
    var disk: vfs.Store = undefined;
    disk.init();
    var table: vfs.Table = .{};
    var fake: Fake = .{ .input = "ab" };
    try t.expectEqual(abi.errno.fault, abi.dispatchShell(5, .{ 0, 0, 2, 0, 0, 0 }, &fake, &disk, &table).value);
    try t.expectEqual(@as(usize, 0), fake.reads);
    try t.expectEqual(@as(i64, 2), abi.dispatchShell(5, .{ 0, 0x2000, 4, 0, 0, 0 }, &fake, &disk, &table).value);
    try t.expectEqualStrings("ab", fake.outgoing[0..2]);
    try t.expectEqual(abi.errno.again, abi.dispatchShell(5, .{ 0, 0x2000, 1, 0, 0, 0 }, &fake, &disk, &table).value);
    try t.expectEqual(abi.errno.too_large, abi.dispatchShell(6, .{ 0, 0x2000, 1, 0, 0, 0 }, &fake, &disk, &table).value);
    try t.expectEqual(abi.errno.fault, abi.dispatchShell(6, .{ 0, 0, 32, 0, 0, 0 }, &fake, &disk, &table).value);
    try t.expectEqual(@as(i64, 11), abi.dispatchShell(6, .{ 0, 0x2000, 32, 0, 0, 0 }, &fake, &disk, &table).value);
    try t.expectEqualStrings("welcome.txt", fake.outgoing[0..11]);
    try t.expectEqual(@as(i64, 0), abi.dispatchShell(6, .{ 1, 0, 1, 0, 0, 0 }, &fake, &disk, &table).value);
    try t.expectEqual(@as(usize, 0), table.count());
}

test "exec es acción fija exclusivamente para el contexto shell" {
    const t = std.testing;
    var disk: vfs.Store = undefined;
    disk.init();
    var table: vfs.Table = .{};
    var fake: Fake = .{ .incoming = "demo" };
    const args = [6]u64{ 0x1000, 4, 0, 0, 0, 0 };
    try t.expect(abi.dispatchShell(7, args, &fake, &disk, &table) == .exec);
    try t.expectEqual(abi.errno.no_sys, abi.dispatchFiles(7, args, &fake, &disk, &table).value);
    try t.expectEqual(abi.errno.fault, abi.dispatchShell(7, .{ 0, 4, 0, 0, 0, 0 }, &fake, &disk, &table).value);
    fake.incoming = "evil";
    try t.expectEqual(abi.errno.no_entry, abi.dispatchShell(7, args, &fake, &disk, &table).value);
}
