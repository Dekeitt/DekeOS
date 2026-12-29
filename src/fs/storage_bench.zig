//! Solo perfil instrumentado: A/B del mismo driver y volumen, sin temporizar UART.
//! Los ticks de CNTPCT son tiempo del contador, no ciclos de CPU.
const vfs = @import("fat_vfs.zig");
const block = @import("../drivers/virtio_block.zig");
const cpu = @import("../arch/aarch64/cpu.zig");
const uart = @import("../drivers/pl011.zig");

const mounts: u64 = 32;
const reads: u64 = 128;
const template = "NanoOS FAT16 fragmented storage demo.\n";
const length = 700;
const Result = struct { mount_ticks: u64, mount_io: u64, read_ticks: u64, read_io: u64 };
fn measure(dev: *block.Block, comptime cached: bool) !Result {
    var store = vfs.StoreConfigured(block.Block, cached){ .device = dev };
    const begin_io = dev.reads;
    const begin = cpu.nano_timer_counter();
    for (0..mounts) |_| {
        try store.mount();
        if (store.vol.count != 4) return error.BenchFixture;
    }
    const mount_ticks = cpu.nano_timer_counter() -% begin;
    const read_begin = dev.reads;
    const begin_read = cpu.nano_timer_counter();
    var table: vfs.Table = .{};
    for (0..reads) |_| {
        const fd = try store.open(&table, "/welcome.txt", 1);
        var pos: usize = 0;
        while (true) {
            const bytes = try store.peekRead(&table, fd, 173);
            if (bytes.len == 0) break;
            for (bytes) |byte| {
                if (pos >= length or byte != template[pos % template.len]) return error.BenchFixture;
                pos += 1;
            }
            store.commitRead(&table, fd, bytes.len);
        }
        try store.close(&table, fd);
        if (pos != length) return error.BenchFixture;
    }
    const read_ticks = cpu.nano_timer_counter() -% begin_read;
    const mount_io = read_begin - begin_io;
    const read_io = dev.reads - read_begin;
    if (mount_io != mounts * @as(u64, if (cached) 4 else 14) or
        read_io != reads * @as(u64, if (cached) 2 else 6) or
        mount_ticks == 0 or read_ticks == 0 or dev.writes != 0 or dev.flushes != 0)
        return error.BenchAccounting;
    return .{.mount_ticks=mount_ticks,.mount_io=mount_io,.read_ticks=read_ticks,.read_io=read_io};
}
fn print(index: usize, cached: bool, result: Result) void {
    uart.write("BENCH sample=");
    uart.writeDecimal(index);
    uart.write(" cache=");
    uart.writeDecimal(@intFromBool(cached));
    uart.write(" mount_ticks=");
    uart.writeDecimal(result.mount_ticks);
    uart.write(" mount_io=");
    uart.writeDecimal(result.mount_io);
    uart.write(" read_ticks=");
    uart.writeDecimal(result.read_ticks);
    uart.write(" read_io=");
    uart.writeDecimal(result.read_io);
    uart.write("\n");
}
pub fn run(dev: *block.Block) !void {
    if (!dev.read_only) return error.BenchRequiresReadOnly;
    uart.write("BENCH freq=");
    uart.writeDecimal(cpu.nano_timer_frequency());
    uart.write(" mounts=");
    uart.writeDecimal(mounts);
    uart.write(" reads=");
    uart.writeDecimal(reads);
    uart.write("\n");
    _ = try measure(dev,false);
    _ = try measure(dev,true);
    for (0..9) |sample| {
        // Alternar el orden reduce sesgos de calentamiento o del runner.
        if (sample % 2 == 0) {
            const a = try measure(dev,false);
            const b = try measure(dev,true);
            print(sample,false,a);
            print(sample,true,b);
        } else {
            const b = try measure(dev,true);
            const a = try measure(dev,false);
            print(sample,true,b);
            print(sample,false,a);
        }
    }
    uart.write("NANO_BENCH_OK\n");
}
