//! Vectores EL1: BRK y Data Abort deliberados, IRQ de CNTP; otros son fatales.
const cpu = @import("cpu.zig");
const options = @import("boot_options");
const uart = @import("../../drivers/pl011.zig");
const gic = @import("../../drivers/gicv2.zig");
const timer = @import("../../drivers/generic_timer.zig");

/// Contrato binario con vectors.S; no es todavía el contexto de un proceso EL0.
const Frame = extern struct {
    gpr: [31]u64,
    slot: u64,
    elr: u64,
    spsr: u64,
    esr: u64,
    far: u64,
    fpcr: u64,
    fpsr: u64,
    simd: [64]u64, // 32 registros de 128 bits, como pares de palabras.
};

comptime {
    if (@sizeOf(Frame) != 816 or @offsetOf(Frame, "slot") != 248 or
        @offsetOf(Frame, "elr") != 256 or @offsetOf(Frame, "spsr") != 264 or
        @offsetOf(Frame, "esr") != 272 or @offsetOf(Frame, "far") != 280 or
        @offsetOf(Frame, "fpcr") != 288 or @offsetOf(Frame, "fpsr") != 296 or
        @offsetOf(Frame, "simd") != 304)
        @compileError("Frame no coincide con vectors.S");
}

const sync_el1h = 4;
const irq_el1h = 5;
const brk_ec = 0x3c;
const brk_imm = 0x4e41;
// 0: fuera de prueba, 1: espera el BRK exacto, 2: manejador confirmó BRK.
var probe_state: u8 = 0;

fn probeState() *volatile u8 {
    return &probe_state;
}

pub fn install() u64 {
    return cpu.nano_install_vectors();
}

pub fn probe() bool {
    probeState().* = 1;
    const registers_ok = cpu.nano_exception_probe() == 1;
    const returned = probeState().* == 2;
    probeState().* = 0;
    return registers_ok and returned;
}

// La recuperación solo está armada durante una llamada a nano_protected_write.
var fault_state: u8 = 0;
var fault_target: u64 = 0;

pub fn probeProtectedWrite(target: u64, value: u64) bool {
    const state: *volatile u8 = &fault_state;
    const address: *volatile u64 = &fault_target;
    address.* = target;
    state.* = 1;
    cpu.nano_protected_write(target, value);
    const recovered = state.* == 2;
    state.* = 0;
    address.* = 0;
    return recovered;
}

fn diagnostic(frame: *const Frame) void {
    uart.write("slot=");
    uart.writeDecimal(frame.slot);
    uart.write(" ESR=");
    uart.writeHex(frame.esr);
    uart.write(" ELR=");
    uart.writeHex(frame.elr);
    uart.write(" FAR=");
    uart.writeHex(frame.far);
    uart.write(" SPSR=");
    uart.writeHex(frame.spsr);
    uart.write("\n");
}

fn fatal(frame: *const Frame, reason: []const u8) noreturn {
    cpu.nano_mask_all();
    uart.write("FATAL EXCEPTION: ");
    uart.write(reason);
    uart.write("\n");
    diagnostic(frame);
    while (true) cpu.nano_wait_event();
}

/// Llamada desde ensamblador con IRQ enmascaradas; no permitir reentrada.
export fn nano_handle_exception(frame: *Frame) callconv(.c) void {
    switch (frame.slot) {
        sync_el1h => {
            const ec = (frame.esr >> 26) & 0x3f;
            const imm = frame.esr & 0xffff;
            if (options.probes and probeState().* == 1 and ec == brk_ec and imm == brk_imm and
                frame.elr == @intFromPtr(&cpu.nano_test_brk))
            {
                uart.write("EXC: BRK ");
                diagnostic(frame);
                probeState().* = 2;
                // Solo esta instrucción BRK identificada explícitamente se omite.
                frame.elr += 4;
                return;
            }
            const state: *volatile u8 = &fault_state;
            const target: *volatile u64 = &fault_target;
            // EC=0x25 (Data Abort EL1), DFSC=0x0f (permiso L3), WnR=1,
            // FnV=0, S1PTW=0, IL=1, FAR y PC exactos.
            if (options.probes and state.* == 1 and ec == 0x25 and frame.esr & 0x3f == 0x0f and
                frame.esr & (1 << 6) != 0 and frame.esr & ((1 << 10) | (1 << 7)) == 0 and
                frame.esr & (1 << 25) != 0 and frame.spsr & 0xf == 5 and
                frame.far == target.* and frame.elr == @intFromPtr(&cpu.nano_test_store))
            {
                uart.write("EXC: DATA_ABORT ");
                diagnostic(frame);
                state.* = 2;
                frame.elr += 4;
                return;
            }
            fatal(frame, "sincrona EL1 no recuperable");
        },
        irq_el1h => {
            const token = gic.acknowledge();
            const id = gic.interruptId(token);
            if (gic.isSpecial(id)) return;
            if (id == gic.timer_intid and timer.onInterrupt()) {
                gic.end(token);
                return;
            }
            // Un ID válido requiere EOI incluso si vamos a detenernos por error.
            gic.end(token);
            uart.write("IRQ inesperada INTID=");
            uart.writeDecimal(id);
            uart.write("\n");
            fatal(frame, "IRQ no reconocida o temporizador sin ISTATUS");
        },
        else => fatal(frame, "vector no soportado"),
    }
}
