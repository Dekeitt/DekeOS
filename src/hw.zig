//! GIC, reloj y VirtIO 1.x por MMIO. No hay manejadores: las interrupciones están
//! enmascaradas y solo sirven para despertar a `wfi`.
const main = @import("main.zig");

pub const ram_delta: usize = 0x40000000 - 0xa00000;
const slots: usize = 0x600000;
const gicd: usize = 0x200000;
const gicc: usize = 0x210000;
const timer_irq = 27;

pub inline fn reg(address: usize) *volatile u32 {
    return @ptrFromInt(address);
}
/// Dirección física de un dato en RAM, la que usan los dispositivos.
pub inline fn physical(p: anytype) u64 {
    return @intFromPtr(p) + ram_delta;
}
pub inline fn barrier() void {
    asm volatile ("dmb ish" ::: .{ .memory = true });
}

pub fn initInterrupts() void {
    reg(gicd).* = 1;
    reg(gicd + 0x100).* = 1 << timer_irq;
    reg(gicd + 0x104).* = 0xffff0000; // las 32 ranuras VirtIO: 48 a 79
    reg(gicd + 0x108).* = 0xffff;
    reg(gicc + 4).* = 0xff;
    reg(gicc).* = 1;
}

pub var timer_fired: bool = false;
/// Un solo aviso dentro de `ticks` del contador; rearmarlo sustituye al anterior.
pub fn arm(ticks: u32) void {
    timer_fired = false;
    asm volatile (
        \\msr cntv_tval_el0, %[t]
        \\msr cntv_ctl_el0, %[on]
        :
        : [t] "r" (@as(u64, ticks)),
          [on] "r" (@as(u64, 1)),
    );
}

/// Contador del reloj, siempre en marcha.
pub fn now() u32 {
    return @truncate(asm volatile ("mrs %[t], cntvct_el0"
        : [t] "=r" (-> u64),
    ));
}

/// Duerme hasta que haya una interrupción pendiente y apaga su origen. Son de nivel: si
/// el dispositivo avisa entre la comprobación y el `wfi`, este vuelve en el acto.
pub fn wait() void {
    asm volatile ("dsb sy\nwfi" ::: .{ .memory = true });
    const id = reg(gicc + 0x18).* & 1023; // la más prioritaria pendiente, sin aceptarla
    if (id == timer_irq) {
        asm volatile ("msr cntv_ctl_el0, xzr\nisb");
        timer_fired = true;
    } else if (id < 80) reg(slots + 0x64 + (id - 48) * 0x200).* = 3;
}
/// Lo mismo cuando se espera a otro dispositivo: mientras, la entrada no se pierde.
pub inline fn waitBusy() void {
    wait();
    main.collect();
}

const Desc = extern struct { addr: u64, len: u32, flags: u16, next: u16 };

/// Cola en la que cada descriptor tiene siempre el mismo búfer. El dispositivo puede
/// terminar en cualquier orden: solo se reutiliza lo que él ha devuelto, por su número.
pub fn Queue(comptime n: u16) type {
    return extern struct {
        desc: [n]Desc align(16),
        avail: extern struct { flags: u16, idx: u16, ring: [n]u16 },
        used: extern struct { flags: u16 align(4), idx: u16, ring: [n]extern struct { id: u32, len: u32 } },
        const Self = @This();
        pub const mask = n - 1;

        pub inline fn setup(self: *Self, dev: usize, index: u32) void {
            configure(dev, index, n, @truncate(physical(self)));
        }
        pub inline fn done(self: *Self) u16 {
            const seen = @as(*volatile u16, &self.used.idx).*;
            barrier();
            return seen;
        }
        /// Pone en la posición `at` un descriptor libre y dice cuál. Con `depth` peticiones
        /// en vuelo como mucho, el que devolvió la posición `at − depth` ya está libre. Las
        /// primeras `depth` veces no ha devuelto ninguno: los deja escritos quien configura.
        pub inline fn take(self: *Self, at: u16, depth: u16) u16 {
            const id: u16 = @truncate((&self.used.ring)[(at -% depth) & mask].id & mask);
            (&self.avail.ring)[at & mask] = id;
            return id;
        }
        pub inline fn publish(self: *Self, idx: u16) void {
            barrier();
            @as(*volatile u16, &self.avail.idx).* = idx;
        }
        pub inline fn kick(self: *Self, dev: usize, index: u32) void {
            _ = self;
            barrier();
            reg(dev + 0x50).* = index;
        }
    };
}

noinline fn configure(dev: usize, index: u32, n: u32, at: u32) void {
    const avail = at + n * 16;
    reg(dev + 0x30).* = index;
    reg(dev + 0x38).* = n;
    reg(dev + 0x80).* = at;
    reg(dev + 0x90).* = avail;
    reg(dev + 0xa0).* = avail + ((4 + n * 2 + 3) & ~@as(u32, 3)); // alineado también con un solo elemento
    reg(dev + 0x44).* = 1;
}

pub const Id = enum(u32) { block = 2, gpu = 16, input = 18, _ };
/// Las ranuras se llenan desde la última: la primera vacía termina la búsqueda.
pub fn device(i: usize) ?struct { usize, Id } {
    const base = slots + (31 - i) * 0x200;
    const id = reg(base + 8).*;
    return if (id == 0) null else .{ base, @enumFromInt(id) };
}
/// Deja el dispositivo listo para configurar colas; `run` lo pone en marcha.
pub fn open(dev: usize) void {
    reg(dev + 0x70).* = 0;
    reg(dev + 0x70).* = 3;
    reg(dev + 0x24).* = 1;
    reg(dev + 0x20).* = 1; // solo VIRTIO_F_VERSION_1
    reg(dev + 0x70).* = 11;
}
pub fn run(dev: usize) void {
    reg(dev + 0x70).* = 15;
}
