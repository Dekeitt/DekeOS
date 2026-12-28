//! EL0: cliente de la ABI experimental v1. Sin MMIO ni privilegios.
const line = @import("line.zig");
extern fn nano_call(u64, u64, u64, u64) i64;
var marker: u64 = 0x4e414e4f;
var editor: line.Line = .{};
const again = -11;

fn output(bytes: []const u8) void {
    var pos: usize = 0;
    while (pos < bytes.len) {
        const n = nano_call(1, 1, @intFromPtr(bytes.ptr + pos), @min(256, bytes.len - pos));
        if (n == again) continue;
        if (n <= 0) return;
        pos += @intCast(n);
    }
}

fn decimal(value: i64) void {
    if (value < 0) {
        output("?");
        return;
    }
    var n: u64 = @intCast(value);
    var buf: [20]u8 = undefined;
    var i: usize = buf.len;
    while (true) {
        i -= 1;
        buf[i] = '0' + @as(u8, @intCast(n % 10));
        n /= 10;
        if (n == 0) break;
    }
    output(buf[i..]);
}

fn list() void {
    var name: [32]u8 = undefined;
    var index: u64 = 0;
    while (true) : (index += 1) {
        const n = nano_call(6, index, @intFromPtr(&name), name.len);
        if (n == 0) break;
        if (n < 0 or n > @as(i64, name.len)) {
            output("error: ls\r\n");
            break;
        }
        output("/");
        output(name[0..@intCast(n)]);
        output("\r\n");
    }
}

fn cat(path: []const u8) void {
    const fd = nano_call(3, @intFromPtr(path.ptr), path.len, 1);
    if (fd < 0) {
        output("error: open\r\n");
        return;
    }
    const handle: u64 = @intCast(fd);
    defer _ = nano_call(4, handle, 0, 0);
    var buf: [256]u8 = undefined;
    while (true) {
        const n = nano_call(5, handle, @intFromPtr(&buf), buf.len);
        if (n == 0) break;
        if (n < 0 or n > @as(i64, buf.len)) {
            output("error: read\r\n");
            break;
        }
        // Una escritura por tramo entre saltos de línea, no una por carácter.
        var rest: []const u8 = buf[0..@intCast(n)];
        while (rest.len != 0) {
            const end = for (rest, 0..) |c, i| {
                if (c == '\n') break i;
            } else rest.len;
            if (end != 0) output(rest[0..end]);
            if (end == rest.len) break;
            output("\r\n");
            rest = rest[end + 1 ..];
        }
    }
}

fn execute(command: line.Command) void {
    switch (command) {
        .empty => {},
        .help => output("help | ls | cat /file | sysinfo | run demo | exit\r\n"),
        .ls => list(),
        .cat => |path| cat(path),
        .sysinfo => {
            output("ABI=");
            decimal(nano_call(0, 0, 0, 0));
            output(" ticks=");
            decimal(nano_call(0, 1, 0, 0));
            output(" max_io=");
            decimal(nano_call(0, 2, 0, 0));
            output("\r\n");
        },
        .run => |name| {
            _ = nano_call(7, @intFromPtr(name.ptr), name.len, 0);
            output("error: program\r\n"); // éxito: no vuelve a esta imagen
        },
        .exit => {
            _ = nano_call(2, 0, 0, 0);
            unreachable;
        },
        .invalid => output("error: arguments\r\n"),
        .unknown => output("error: unknown command\r\n"),
    }
}

export fn _start() callconv(.c) noreturn {
    const data: *volatile u64 = &marker;
    if (data.* != 0x4e414e4f) {
        _ = nano_call(2, 99, 0, 0);
        unreachable;
    }
    output("NanoOS shell (EL0)\r\nnano> ");
    var byte: u8 = 0;
    while (true) {
        const n = nano_call(5, 0, @intFromPtr(&byte), 1);
        if (n == again) continue;
        if (n != 1) {
            _ = nano_call(2, 98, 0, 0);
            unreachable;
        }
        const event = editor.push(byte);
        switch (event) {
            .none => {},
            .echo => output(&.{byte}),
            .erase => output("\x08 \x08"),
            .ready, .overflow => {
                output("\r\n");
                if (event == .overflow) output("error: line too long\r\n") else execute(line.parse(editor.view()));
                editor.clear();
                output("nano> ");
            },
        }
    }
}
