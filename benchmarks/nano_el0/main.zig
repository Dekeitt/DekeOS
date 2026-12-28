extern fn nano_call(u64,u64,u64,u64) i64;
extern fn work(u64) u64;
export var marker: u64 = 1;
fn output(s: []const u8) void {
    var i: usize=0;
    while(i<s.len) {
        const n=nano_call(1,1,@intFromPtr(s.ptr+i),s.len-i);
        if(n == -11) continue;
        if(n<=0) unreachable;
        i+=@intCast(n);
    }
}
fn number(value: u64) void {
    var buf:[24]u8=undefined;
    var n=value;
    var i:usize=buf.len;
    while(true) {
        i-=1; buf[i]='0'+@as(u8,@intCast(n%10)); n/=10;
        if(n==0) break;
    }
    output(buf[i..]);
}
fn counter() u64 {
    return asm volatile ("isb; mrs %[v], cntpct_el0" : [v] "=r" (-> u64) :: .{ .memory = true });
}
// Measure production ABI paths, not a synthetic no-op exception.
fn syscallSamples(name: []const u8, id: u64, arg0: u64, expected: i64) void {
    for (0..11) |_| {
        const a = counter();
        var passed: u64 = 0;
        for (0..1000) |_| {
            if (nano_call(id,arg0,0,0) != expected) {
                output("NB SVC BAD\n");
                unreachable;
            }
            passed += 1;
        }
        const b = counter();
        output("NB SVC "); output(name); output(" "); number(b-a);
        output(" "); number(passed); output("\n");
    }
}
export fn _start() callconv(.c) noreturn {
    const freq=asm volatile ("mrs %[v], cntfrq_el0" : [v] "=r" (-> u64));
    output("NB FREQ "); number(freq); output("\n");
    for(0..11) |_| {
        const a=counter();
        const result=work(@as(*volatile u64,&marker).*);
        const z=counter();
        output("NB SAMPLE "); number(z-a); output(" "); number(result); output("\n");
    }
    output("NB DONE\n");
    // The compute-only harness stops at NB DONE. The syscall harness
    // continues reading until all ABI measurements have completed.
    syscallSamples("info-version",0,0,1);
    syscallSamples("write-zero",1,1,0);
    syscallSamples("unknown-id",0xffff,0,-38);
    output("NB SVC DONE\n");
    _=nano_call(2,7,0,0);
    unreachable;
}
