//! Temporizador genérico ARM: CNTP de EL1, conectado al PPI 30.
//! Es un reloj periódico aproximado para la planificación preventiva; no un RTC.

const cpu = @import("../arch/aarch64/cpu.zig");

pub const tick_hz: u64 = 10;
var interval: u64 = 0;
var counter: u64 = 0;

fn tickStorage() *volatile u64 {
    // Solo un núcleo; IRQ y código EL1 leen/escriben el mismo contador alineado.
    return &counter;
}

/// Desactivar la fuente y obtener intervalo a partir de CNTFRQ_EL0.
pub fn prepare() ?u64 {
    cpu.nano_timer_disable();
    tickStorage().* = 0;
    const frequency = cpu.nano_timer_frequency();
    if (frequency < tick_hz) return null;
    const period_ticks = frequency / tick_hz;
    // TVAL interpreta el intervalo como entero con signo de 32 bits.
    if (period_ticks > 0x7fff_ffff) return null;
    interval = period_ticks;
    return frequency;
}

/// Debe ejecutarse después de prepare() y GIC.init().
pub fn start() void {
    cpu.nano_timer_program(interval);
}

/// Solo el manejador IRQ llama a esta función; no hace I/O serie.
pub fn onInterrupt() bool {
    // ISTATUS (bit 2) confirma que el comparador físico realmente expiró.
    if ((cpu.nano_timer_control() & (1 << 2)) == 0) return false;
    cpu.nano_timer_program(interval); // Desactiva nivel IRQ rearmando el comparador.
    tickStorage().* = tickStorage().* +% 1;
    return true;
}

pub fn ticks() u64 {
    return tickStorage().*;
}
