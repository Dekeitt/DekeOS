//! GICv2 para QEMU virt-8.2, secure=off, un único CPU.
//! Se habilita únicamente el PPI del temporizador físico de EL1.

const cpu = @import("../arch/aarch64/cpu.zig");
const distributor: usize = 0x0800_0000;
const interface: usize = 0x0801_0000;

pub const timer_intid: u32 = 30;

fn dist(offset: usize) *volatile u32 {
    return @ptrFromInt(distributor + offset);
}

fn iface(offset: usize) *volatile u32 {
    return @ptrFromInt(interface + offset);
}

fn priority(id: u32) *volatile u8 {
    return @ptrFromInt(distributor + 0x400 + @as(usize, id));
}

/// IRQ enmascaradas en la CPU mientras configuramos el GIC.
pub fn init() void {
    dist(0x000).* = 0; // GICD_CTLR
    iface(0x000).* = 0; // GICC_CTLR
    cpu.nano_dsb();

    // Deshabilitar todas las líneas implementadas antes de seleccionar una.
    const banks = (dist(0x004).* & 0x1f) + 1; // GICD_TYPER.ITLinesNumber
    var i: usize = 0;
    while (i < banks) : (i += 1) {
        dist(0x180 + 4 * i).* = 0xffff_ffff; // GICD_ICENABLERn
        dist(0x280 + 4 * i).* = 0xffff_ffff; // GICD_ICPENDRn
    }

    // Los PPI son locales al CPU. El temporizador es de nivel, no de flanco.
    // En el perfil sin extensiones de seguridad usamos el grupo 0.
    dist(0x080).* = 0; // GICD_IGROUPR0
    const config_bit = @as(u32, 1) << @as(u5, @intCast(2 * (timer_intid - 16) + 1));
    dist(0xc04).* = dist(0xc04).* & ~config_bit; // GICD_ICFGR1
    priority(timer_intid).* = 0x80;

    iface(0x004).* = 0xff; // GICC_PMR: admitir todas las prioridades útiles.
    iface(0x008).* = 0; // GICC_BPR
    dist(0x100).* = @as(u32, 1) << @as(u5, @intCast(timer_intid)); // ISENABLER0
    dist(0x000).* = 1;
    iface(0x000).* = 1;
    cpu.nano_dsb();
}

/// Leer IAR cambia una interrupción pendiente a activa.
pub fn acknowledge() u32 {
    return iface(0x00c).*;
}

pub fn interruptId(token: u32) u32 {
    return token & 0x3ff;
}

/// INTID 1020-1023: valores especiales, no se escribe un EOI para ellos.
pub fn isSpecial(id: u32) bool {
    return id >= 1020;
}

/// La fuente de nivel debe quedar desactivada antes de finalizar la IRQ.
pub fn end(token: u32) void {
    cpu.nano_dsb();
    iface(0x010).* = token; // GICC_EOIR: conservar token completo.
    cpu.nano_dsb();
}
