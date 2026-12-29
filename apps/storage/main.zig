//! Shell de almacenamiento independiente. No conoce sectores ni DMA.
const std = @import("std");
extern fn nano_call(u64,u64,u64,u64) i64;
var marker: u64 = 0x4e414e4f;
fn out(bytes: []const u8) void {
    var pos: usize = 0;
    while (pos < bytes.len) {
        const n = nano_call(1,1,@intFromPtr(bytes.ptr+pos),@min(bytes.len-pos,256));
        if (n == -11) continue;
        if (n <= 0) return;
        pos += @intCast(n);
    }
}
fn exit(code: u64) noreturn {
    _ = nano_call(2,code,0,0);
    unreachable;
}
fn err(value: i64) void {
    out(switch(value) { -2=>"ERR NOENTRY\n",-9=>"ERR BADFD\n",-11=>"ERR BUSY\n",-13=>"ERR ACCESS\n",-14=>"ERR FAULT\n",-22=>"ERR INVALID\n",-28=>"ERR NOSPACE\n",else=>"ERR IO\n" });
}
fn list() void {
    var name: [32]u8 = undefined;
    for (0..8) |i| {
        const n = nano_call(6,i,@intFromPtr(&name),name.len);
        if (n == 0) break;
        if (n < 0 or n > @as(i64,name.len)) {
            err(n);
            return;
        }
        out("/");
        out(name[0..@intCast(n)]);
        out("\n");
    }
}
fn cat(path: []const u8) void {
    const fd = nano_call(3,@intFromPtr(path.ptr),path.len,1);
    if (fd < 0) {
        err(fd);
        return;
    }
    defer _ = nano_call(4,@intCast(fd),0,0);
    var data: [173]u8 = undefined;
    while (true) {
        const n = nano_call(5,@intCast(fd),@intFromPtr(&data),data.len);
        if (n == 0) break;
        if (n < 0 or n > @as(i64,data.len)) {
            err(n);
            return;
        }
        out(data[0..@intCast(n)]);
    }
    out("\n");
}
fn put(path: []const u8,bytes: []const u8) void {
    const fd = nano_call(3,@intFromPtr(path.ptr),path.len,2);
    if (fd < 0) {
        err(fd);
        return;
    }
    const n = nano_call(1,@intCast(fd),@intFromPtr(bytes.ptr),bytes.len);
    const closed = nano_call(4,@intCast(fd),0,0);
    if (n < 0) err(n) else if (n != @as(i64,@intCast(bytes.len)) or closed != 0) out("ERR IO\n") else out("SAVED\n");
}
/// Reemplaza o crea el archivo entero; close lo confirma.
fn save(path: []const u8,bytes: []const u8) void {
    const fd = nano_call(3,@intFromPtr(path.ptr),path.len,14);
    if (fd < 0) return err(fd);
    const n = nano_call(1,@intCast(fd),@intFromPtr(bytes.ptr),bytes.len);
    const closed = nano_call(4,@intCast(fd),0,0);
    if (n < 0) err(n) else if (closed < 0) err(closed) else out("SAVED\n");
}
fn copy(from: []const u8,to: []const u8) void {
    const source = nano_call(3,@intFromPtr(from.ptr),from.len,1);
    if (source < 0) return err(source);
    defer _ = nano_call(4,@intCast(source),0,0);
    const target = nano_call(3,@intFromPtr(to.ptr),to.len,14);
    if (target < 0) return err(target);
    var data: [200]u8 = undefined;
    while (true) {
        const n = nano_call(5,@intCast(source),@intFromPtr(&data),data.len);
        if (n < 0) exit(6); // salir sin cerrar abandona la copia a medias
        if (n == 0) break;
        const written = nano_call(1,@intCast(target),@intFromPtr(&data),@intCast(n));
        if (written != n) {
            _ = nano_call(4,@intCast(target),0,0); // ya descartada por el error
            return err(written);
        }
    }
    const closed = nano_call(4,@intCast(target),0,0);
    if (closed < 0) err(closed) else out("SAVED\n");
}
fn command(line: []const u8) void {
    if (std.mem.eql(u8,line,"ls")) {
        list();
    } else if (std.mem.eql(u8,line,"probe")) {
        probe();
    } else if (std.mem.eql(u8,line,"exit")) {
        exit(0);
    } else if (std.mem.startsWith(u8,line,"cat ")) {
        cat(line[4..]);
    } else if (std.mem.startsWith(u8,line,"put ") or std.mem.startsWith(u8,line,"save ") or std.mem.startsWith(u8,line,"cp ")) {
        const rest = line[std.mem.indexOfScalar(u8,line,' ').?+1..];
        const i = std.mem.indexOfScalar(u8,rest,' ') orelse {
            out("ERR INVALID\n");
            return;
        };
        if (i==0 or i+1==rest.len) {
            out("ERR INVALID\n");
            return;
        }
        switch (line[0]) {
            'p' => put(rest[0..i],rest[i+1..]),
            's' => save(rest[0..i],rest[i+1..]),
            else => copy(rest[0..i],rest[i+1..]),
        }
    } else if (line.len != 0) out("ls | cat /file | put /file TEXT | save /file TEXT | cp /from /to | probe | exit\n");
}
fn probe() void {
    const path: []const u8 = "/welcome.txt";
    const note: []const u8 = "/note.txt";
    const ro: []const u8 = "/ro.txt";
    if (nano_call(3,0x0a000000,3,1)!=-14 or nano_call(3,@intFromPtr(note.ptr),note.len,15)!=-13 or
        nano_call(3,@intFromPtr(ro.ptr),ro.len,2)!=-13 or nano_call(5,99,0,1)!=-9) exit(2);
    const fd=nano_call(3,@intFromPtr(path.ptr),path.len,1);
    if (fd<0) exit(3);
    var b: [4]u8 = undefined;
    if (nano_call(5,@intCast(fd),0x0a000000,4)!=-14 or
        nano_call(5,@intCast(fd),@intFromPtr(&b),b.len)!=4 or !std.mem.eql(u8,&b,"Nano") or
        nano_call(4,@intCast(fd),0,0)!=0) exit(4);
    out("STORAGE USER OK\n");
}
export fn _start() callconv(.c) noreturn {
    if (@as(*volatile u64,&marker).*!=0x4e414e4f) exit(1);
    out("NanoOS FAT16 EL0\n");
    var line:[128]u8=undefined;
    var len:usize=0;
    var overflow=false;
    var c:u8=0;
    while (true) {
        out("disk> ");
        while (true) {
            if (nano_call(5,0,@intFromPtr(&c),1)!=1) exit(5);
            if (c=='\n' or c=='\r') break;
            if (c==8 or c==127) {
                if (len>0) len-=1;
            } else if (c>=32 and c<=126) {
                if (len==line.len) overflow=true else {
                    line[len]=c;
                    len+=1;
                }
            }
        }
        if (overflow) out("ERR INVALID\n") else command(line[0..len]);
        len=0;
        overflow=false;
    }
}
