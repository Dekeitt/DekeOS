//! Contrato compartido por los vectores y el scheduler.
/// Contrato binario con vectors.S; SP_EL0 se gestiona aparte durante la prueba EL0; no es un contexto de proceso.
pub const Frame = extern struct {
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

