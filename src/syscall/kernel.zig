//! Despacho SVC y backend del kernel. Solo ventana de prueba EL0 activa.
const abi = @import("abi.zig");
const span = @import("range.zig");
const paging = @import("../memory/paging.zig");
const physical = @import("../memory/physical.zig");
const virtual = @import("../memory/virtual.zig");
const cpu = @import("../arch/aarch64/cpu.zig");
const Frame = @import("../arch/aarch64/context.zig").Frame;
const uart = @import("../drivers/pl011.zig");
const timer = @import("../drivers/generic_timer.zig");
const protocol = @import("../user/protocol.zig");

comptime {
    if (span.page_size != paging.page_size or span.va_limit != paging.va_limit or span.pa_limit != paging.pa_limit)
        @compileError("geometria de rango y MMU incompatible");
}

/// Capturar solo marcos de la rama del contexto actual, nunca datos de EL0.
/// El llamador mantiene la rama publicada y IRQ enmascaradas durante copy.
pub const Window = struct {
    pages: [3]span.Page,

    pub fn fromBranch(code_pa: u64, branch: *const paging.UserBranch) Window {
        return .{ .pages = .{
            .{ .va = paging.user_code_va, .pa = code_pa, .access = .rx },
            .{ .va = paging.user_data_va, .pa = branch.dataPA(), .access = .rw },
            .{ .va = paging.user_stack_va, .pa = branch.stackPA(), .access = .rw },
        } };
    }

    fn validatePage(page: span.Page) !void {
        const kind: paging.Kind = switch (page.access) {
            .rx => .user_code,
            .rw => .user_data,
            .none => return error.NotUserPage,
        };
        if (!virtual.matchesUserPage(page.va, page.pa, kind)) return error.UserDescriptorMismatch;
        const par = cpu.nano_translate_user_read(page.va);
        if (par & 1 != 0 or par & paging.address_mask != page.pa) return error.UserTranslationMismatch;
        switch (page.access) {
            .rx => {
                if (physical.allocator.state(page.pa) != .reserved or
                    !virtual.matchesUserPage(page.pa, page.pa, .rodata)) return error.InvalidCodeAlias;
            },
            .rw => {
                if (physical.allocator.state(page.pa) != .allocated or
                    !virtual.isWritableIdentityFrame(page.pa)) return error.InvalidDataAlias;
            },
            .none => unreachable,
        }
    }

    pub fn copyFromUser(self: *Window, address: u64, destination: []u8) !void {
        if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
        const plan = try span.plan(&self.pages, address, destination.len);
        // Primero validar TODAS las hojas efectivas. Ninguna lectura parcial
        // y ninguna referencia a VA arbitraria; usar solo PA identidad.
        for (plan.chunks[0..plan.count]) |chunk| try validatePage(chunk.page);
        var copied: usize = 0;
        for (plan.chunks[0..plan.count]) |chunk| {
            const source: [*]const volatile u8 = @ptrFromInt(chunk.page.pa + chunk.offset);
            for (0..chunk.len) |i| destination[copied + i] = source[i];
            copied += chunk.len;
        }
        if (copied != destination.len) return error.CopyAccounting;
    }

    pub fn ticks(_: *Window) u64 {
        return timer.ticks();
    }

    pub fn writeConsole(_: *Window, bytes: []const u8) usize {
        return uart.writeBounded(bytes);
    }
};

/// ERET normal conserva PC/SPSR y todos los registros menos x0. Exit se
/// devuelve como accion al dueño del contexto; nunca toma PC de EL0.
pub fn handle(frame: *Frame, window: *Window) !abi.Reply {
    if (!cpu.irqsMasked() or frame.slot != 8 or !protocol.userOrigin(frame.spsr) or
        frame.esr & ~@as(u64, 0xffff) != 0x56000000 or
        frame.elr < paging.user_code_va + 4 or frame.elr >= paging.user_code_va + paging.page_size or frame.elr % 4 != 0)
        return error.InvalidSyscallOrigin;
    const reply: abi.Reply = if (frame.esr & 0xffff == 0)
        abi.dispatch(frame.gpr[8], frame.gpr[0..6].*, window)
    else
        .{ .value = abi.errno.no_sys }; // no confundir con SVC privado
    switch (reply) {
        .value => |value| frame.gpr[0] = @bitCast(value),
        .exit_code => {},
    }
    return reply;
}
