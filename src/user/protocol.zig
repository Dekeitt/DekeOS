//! Oráculo puro del protocolo de autoprueba. No es una ABI.
const std = @import("std");

pub const user_spsr: u64 = 0x340;
pub fn userOrigin(spsr: u64) bool {
    return spsr & 0x3cf == user_spsr;
}

pub const Fault = struct {
    pc: u64,
    far: u64,
    next_pc: u64,
    ec: u64,
    status: u64,
    write: bool = false,
    pub fn matches(self: Fault, esr: u64, elr: u64, far: u64, spsr: u64) bool {
        if (!userOrigin(spsr) or elr != self.pc or far != self.far or
            esr >> 26 & 0x3f != self.ec or esr & 0x3f != self.status or
            esr & (1 << 25) == 0 or esr & ((1 << 10) | (1 << 7)) != 0)
            return false;
        // WnR definido en Data Abort; no confundirlo con ISS de Instruction Abort.
        if (self.ec == 0x24 and (esr & (1 << 6) != 0) != self.write) return false;
        return self.ec == 0x24 or self.ec == 0x20;
    }
};

pub fn complete(esr: u64, elr: u64, expected_pc: u64, spsr: u64, phase: usize, total: usize, irqs: u64) bool {
    return userOrigin(spsr) and esr == (0x15 << 26 | 1 << 25 | 0x4e42) and
        elr == expected_pc and phase == total and irqs > 0;
}

test "abort EL0 exige EC, DFSC, IL, FAR, ELR, WnR y modo exactos" {
    const t = std.testing;
    const fault: Fault = .{ .pc = 0xc0000040, .far = 0x40108000, .next_pc = 0xc0000044, .ec = 0x24, .status = 0xf };
    const esr = 0x9200000f;
    try t.expect(fault.matches(esr, fault.pc, fault.far, 0x340));
    for ([_]u64{esr ^ 0x40, esr ^ 0x80, esr ^ 0x400, esr ^ 0x2000000, esr ^ 0x4000000, esr ^ 1}) |bad| {
        try t.expect(!fault.matches(bad, fault.pc, fault.far, 0x340));
    }
    try t.expect(!fault.matches(esr, fault.pc + 4, fault.far, 0x340));
    try t.expect(!fault.matches(esr, fault.pc, fault.far + 4, 0x340));
    try t.expect(!fault.matches(esr, fault.pc, fault.far, 0x345));
    try t.expect(!fault.matches(esr, fault.pc, fault.far, 0x3c0));
    const nx: Fault = .{ .pc = 0xc0002000, .far = 0xc0002000, .next_pc = 0xc0000048, .ec = 0x20, .status = 0xf };
    try t.expect(nx.matches(0x8200000f, nx.pc, nx.far, 0x340));
}

test "solo SVC privado exacto tras todos los abortos y una IRQ" {
    const t = std.testing;
    const esr = 0x56004e42;
    const pc = 0xc00000a0;
    try t.expect(complete(esr, pc, pc, 0x340, 7, 7, 1));
    try t.expect(!complete(esr, pc, pc, 0x340, 6, 7, 1));
    try t.expect(!complete(esr, pc, pc, 0x340, 7, 7, 0));
    try t.expect(!complete(esr, pc - 4, pc, 0x340, 7, 7, 1));
    try t.expect(!complete(esr ^ 1, pc, pc, 0x340, 7, 7, 1));
    try t.expect(!complete(esr, pc, pc, 0x345, 7, 7, 1));
}
