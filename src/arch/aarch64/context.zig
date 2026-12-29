//! Contrato compartido por los vectores y el scheduler.
/// Contrato binario con vectors.S; SP_EL0 se gestiona aparte durante la prueba EL0; no es un contexto de proceso.
pub const Frame = extern struct {
    gpr: [31]u64,
    slot: u64,
    elr: u64,
    spsr: u64,
    esr: u64,
    far: u64,
    simd: [8]u64, // q0-q3, como pares de palabras; el resto, en fp.State
};

comptime {
    if (@sizeOf(Frame) != 352 or @offsetOf(Frame, "slot") != 248 or
        @offsetOf(Frame, "elr") != 256 or @offsetOf(Frame, "spsr") != 264 or
        @offsetOf(Frame, "esr") != 272 or @offsetOf(Frame, "far") != 280 or
        @offsetOf(Frame, "simd") != 288)
        @compileError("Frame no coincide con vectors.S");
}
