//! Camino rápido común a los runtimes de IPC: entregar un mensaje sin pasar por
//! el buzón y ceder la CPU a otro proceso sin volver al coordinador. Ambos
//! devuelven false si falta alguna condición; el camino general decide entonces.
const Frame = @import("../arch/aarch64/context.zig").Frame;
const cpu = @import("../arch/aarch64/cpu.zig");
const fp = @import("../arch/aarch64/fp.zig");
const virtual = @import("../memory/virtual.zig");
const audit = @import("../audit.zig");
const span = @import("../syscall/range.zig");
const Window = @import("../syscall/kernel.zig").Window;

/// Una sola copia, de la página del emisor a la del receptor. `to` está
/// bloqueado: su destino completo se validó y auditó, con su espacio activo, al
/// bloquearse, y se vuelve a exigir que siga siendo suyo, escribible y del mismo
/// mapeo. Un rango que cruce página o cualquier duda va por el buzón.
pub fn deliver(from: *Window, source: u64, to: anytype, destination: u64, len: usize) bool {
    var out: span.Plan = undefined;
    var in: span.Plan = undefined;
    span.planInto(&out, from.pages[0..from.count], source, len, .from_user) catch return false;
    const window: *const Window = &to.p.window;
    span.planInto(&in, window.pages[0..window.count], destination, len, .to_user) catch return false;
    if (out.count != 1 or in.count != 1) return false;
    const read = &out.chunks[0];
    const write = &in.chunks[0];
    from.validatePage(read, false) catch return false;
    if (audit.every_time) {
        if (!virtual.matchesProcessPage(&to.p.branch, write.page.va, write.page.pa, .user_data)) return false;
    } else if (!window.isAudited(write.index, true)) return false;
    const bytes: [*]const u8 = @ptrFromInt(read.page.pa + read.offset);
    const target: [*]u8 = @ptrFromInt(write.page.pa + write.offset);
    @memcpy(target[0..len], bytes[0..len]);
    return true;
}

/// Sustituir el contexto interrumpido por otro listo dentro de la excepción. El
/// de `from` ya está guardado. Solo si `to` se auditó con los mapeos actuales y
/// no tiene un receive a medias; en Debug todo pasa por el coordinador, que
/// audita cada conmutación.
pub fn handoff(from: anytype, to: anytype, frame: *Frame) bool {
    if (audit.every_time or to.state != .ready or to.pending or to.audited != virtual.epoch) return false;
    if (!virtual.switchProcess(&from.p.branch, &to.p.branch)) return false;
    fp.activate(&to.fp);
    cpu.nano_write_sp_el0(to.sp);
    frame.* = to.frame;
    to.state = .running;
    return true;
}
