// Experimental shell demo only, with counter access in an isolated CI copy.
extern fn nano_call(u64, u64, u64, u64) i64;
var seed: u16 = 1;
var cells: [256]u16 = undefined;
var pattern: [512]u8 = undefined;
var verify: [512]u8 = undefined;
const path = "/hist";
const welcome = "/welcome.txt";
fn output(s: []const u8) void {
    var i: usize = 0;
    while (i < s.len) {
        const n = nano_call(1, 1, @intFromPtr(s.ptr + i), s.len - i);
        if (n == -11) continue;
        if (n <= 0) unreachable;
        i += @intCast(n);
    }
}
fn number(value: u64) void {
    var buf: [24]u8 = undefined;
    var n = value;
    var i: usize = buf.len;
    while (true) {
        i -= 1;
        buf[i] = '0' + @as(u8, @intCast(n % 10));
        n /= 10;
        if (n == 0) break;
    }
    output(buf[i..]);
}
fn check(ok: bool) void {
    if (!ok) {
        output("NB2 FAIL nano-check\n");
        _ = nano_call(2, 99, 0, 0);
        unreachable;
    }
}
fn counter() u64 {
    return asm volatile ("isb; mrs %[v], cntpct_el0" : [v] "=r" (-> u64) :: .{ .memory = true });
}
fn emit(name: []const u8, k: u64, ops: u64, ticks: u64, proof: u64, freq: u64) void {
    check(ticks <= (@as(u64,0xffffffffffffffff) / 1000000000));
    output("NB2 S "); output(name); output(" "); number(k); output(" "); number(ops);
    output(" "); number(ticks * 1000000000 / freq); output(" "); number(proof); output("\n");
}
fn open(name: []const u8, flags: u64) u64 {
    const fd = nano_call(3, @intFromPtr(name.ptr), name.len, flags);
    check(fd >= 3);
    return @intCast(fd);
}
fn close(fd: u64) void {
    check(nano_call(4, fd, 0, 0) == 0);
}
fn syscall(name: []const u8, id: u64, arg0: u64, expected: i64, k: u64, freq: u64) void {
    const a = counter();
    var passed: u64 = 0;
    for (0..1000) |_| {
        if (nano_call(id, arg0, 0, 0) == expected) passed += 1;
    }
    const b = counter();
    check(passed == 1000);
    emit(name,k,1000,b-a,passed,freq);
}
export fn _start() callconv(.c) noreturn {
    const freq = asm volatile ("mrs %[v], cntfrq_el0" : [v] "=r" (-> u64));
    check(freq > 0 and freq <= 1000000000);
    output("NB2 START nano-v1 32 "); number((1000000000 + freq - 1) / freq); output("\n");
    for (&pattern, 0..) |*v,i| v.* = @truncate(i * 17 + 11);
    for (0..32) |k| {
        var a = counter();
        var x = @as(*volatile u16,&seed).*;
        for (0..100) |_| {
            for (0..10000) |_| x = (x*13+17)&1023;
        }
        var b = counter();
        check(x==449); emit("cpu",k,1000000,b-a,x,freq);
        a=counter();
        var s:u16=1;
        const p:*volatile [256]u16=&cells;
        for (0..127) |r| {
            for (0..256) |i| p[i]=@intCast((i+r)&1023);
            for (0..256) |i| s=(s*3+p[i])&1023;
        }
        b=counter(); check(s==385); emit("memory",k,65024,b-a,s,freq);
        syscall("info-version",0,0,1,k,freq);
        syscall("write-zero",1,1,0,k,freq);
        syscall("unknown-id",0xffff,0,-38,k,freq);
        a=counter();
        for (0..64) |_| close(open(welcome,1));
        b=counter(); emit("open-close",k,64,b-a,64,freq);
        var fd=open(welcome,1);
        a=counter(); const n=nano_call(5,fd,@intFromPtr(&verify),16); b=counter();
        check(n==16); close(fd);
        const expected="NanoOS RAM disk\n";
        for (expected,verify[0..16]) |u,v| check(u==v);
        emit("file-read-16",k,1,b-a,16,freq);
        fd=open(path,2|4|8);
        a=counter();
        const n1=nano_call(1,fd,@intFromPtr(&pattern),256);
        const n2=nano_call(1,fd,@intFromPtr(&pattern[256]),256);
        b=counter(); check(n1==256 and n2==256); close(fd);
        emit("file-write-512",k,1,b-a,512,freq);
        fd=open(path,1);
        a=counter();
        const n3=nano_call(5,fd,@intFromPtr(&verify),256);
        const n4=nano_call(5,fd,@intFromPtr(&verify[256]),256);
        b=counter(); check(n3==256 and n4==256); close(fd);
        for (pattern,verify) |u,v| check(u==v);
        emit("file-read-512",k,1,b-a,512,freq);
    }
    output("NB2 DONE nano-v1\n");
    _=nano_call(2,0,0,0);
    unreachable;
}
