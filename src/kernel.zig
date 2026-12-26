//! NanoOS: primer hito. No hay todavía asignador, MMU ni multitarea.
const uart = @import("drivers/pl011.zig");

// Comprobar que la región BSS queda a cero antes de usar variables globales.
var bss_probe: u64 = 0;

export fn kernel_main(exception_level: u64) callconv(.c) noreturn {
    uart.init();
    uart.write("NanoOS 0.1 | AArch64 / Zig\n");

    if (exception_level != 1) {
        uart.write("BOOT ERROR: expected EL1\n");
        idle();
    }

    const probe: *volatile u64 = &bss_probe;
    if (probe.* != 0) {
        uart.write("BOOT ERROR: BSS not zero\n");
        idle();
    }
    probe.* = 0x4e41_4e4f;

    uart.write("CPU: EL1; BSS: OK\n");
    uart.write("NANO_BOOT_OK\n");
    idle();
}

fn idle() noreturn {
    // IRQ enmascaradas en este hito: no hay aún IDT equivalente (VBAR_EL1).
    while (true) asm volatile ("wfe");
}
