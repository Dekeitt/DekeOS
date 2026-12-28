//! Despacho SVC y backend del contexto EL0 activo.
const options = @import("boot_options");
const abi = @import("abi.zig");
const span = @import("range.zig");
const paging = @import("../memory/paging.zig");
const physical = @import("../memory/physical.zig");
const pmm = @import("../memory/pmm.zig");
const virtual = @import("../memory/virtual.zig");
const cpu = @import("../arch/aarch64/cpu.zig");
const Frame = @import("../arch/aarch64/context.zig").Frame;
const uart = @import("../drivers/pl011.zig");
const timer = @import("../drivers/generic_timer.zig");
const protocol = @import("../user/protocol.zig");
const vfs = @import("../fs/vfs.zig");

comptime {
    if (span.page_size != paging.page_size or span.va_limit != paging.va_limit or span.pa_limit != paging.pa_limit)
        @compileError("geometria de rango y MMU incompatible");
    if (abi.max_path != vfs.max_path) @compileError("limite de ruta ABI/VFS incompatible");
}

/// Capturar solo marcos de la rama del contexto actual, nunca datos de EL0.
/// El llamador mantiene la rama publicada y IRQ enmascaradas durante copy.
pub const Window = struct {
    pages: [paging.process_max_pages]span.Page = undefined,
    count: usize = 0,
    owned: bool = false,

    pub fn fromBranch(code_pa: u64, branch: *const paging.UserBranch) Window {
        var result: Window = .{ .count = 3 };
        result.pages[0..3].* = .{
            .{ .va = paging.user_code_va, .pa = code_pa, .access = .rx },
            .{ .va = paging.user_data_va, .pa = branch.dataPA(), .access = .rw },
            .{ .va = paging.user_stack_va, .pa = branch.stackPA(), .access = .rw },
        };
        return result;
    }

    pub fn initProcess(self: *Window, branch: *const paging.ProcessBranch) void {
        self.count = branch.count;
        self.owned = true;
        for (branch.mappings[0..branch.count], 0..) |mapping, i| {
            self.pages[i] = .{
                .va = mapping.va, .pa = mapping.pa,
                .access = switch (mapping.kind) {
                    .user_code => .rx,
                    .user_rodata => .ro,
                    .user_data => .rw,
                    else => unreachable,
                },
            };
        }
    }

    pub fn executable(self: *const Window, pc: u64) bool {
        if (pc % 4 != 0) return false;
        const base = pc & ~(paging.page_size - 1);
        for (self.pages[0..self.count]) |page| {
            if (page.va == base and page.access == .rx and
                virtual.matchesUserPage(base, page.pa, .user_code)) return true;
        }
        return false;
    }

    fn validatePage(self: *const Window, page: span.Page, writable: bool) !void {
        const kind: paging.Kind = switch (page.access) {
            .rx => .user_code,
            .ro => .user_rodata,
            .rw => .user_data,
            .none => return error.NotUserPage,
        };
        if (!virtual.matchesUserPage(page.va, page.pa, kind)) return error.UserDescriptorMismatch;
        if (writable and page.access != .rw) return error.NotWritable;
        const par = if (writable) cpu.nano_translate_user_write(page.va) else cpu.nano_translate_user_read(page.va);
        if (par & 1 != 0 or par & paging.address_mask != page.pa) return error.UserTranslationMismatch;
        switch (page.access) {
            .rx, .ro => {
                const expected: pmm.State = if (self.owned) .allocated else .reserved;
                if (physical.allocator.state(page.pa) != expected or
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
        const plan = try span.plan(self.pages[0..self.count], address, destination.len);
        // Primero validar TODAS las hojas efectivas. Ninguna lectura parcial
        // y ninguna referencia a VA arbitraria; usar solo PA identidad.
        for (plan.chunks[0..plan.count]) |chunk| try self.validatePage(chunk.page, false);
        var copied: usize = 0;
        for (plan.chunks[0..plan.count]) |chunk| {
            // Un solo CPU con IRQ enmascaradas: EL0 no puede modificar el marco.
            const source: [*]const u8 = @ptrFromInt(chunk.page.pa + chunk.offset);
            @memcpy(destination[copied..][0..chunk.len], source[0..chunk.len]);
            copied += chunk.len;
        }
        if (copied != destination.len) return error.CopyAccounting;
    }

    pub fn validateToUser(self: *Window, address: u64, requested: usize) !void {
        if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
        const plan = try span.planAccess(self.pages[0..self.count], address, requested, .to_user);
        for (plan.chunks[0..plan.count]) |chunk| try self.validatePage(chunk.page, true);
    }

    /// Sin datos, dormir como máximo hasta el siguiente tick y devolver 0: EL0
    /// recibe EAGAIN igual que antes, pero su bucle ya no ocupa la CPU.
    pub fn readConsole(_: *Window, bytes: []u8) usize {
        const count = uart.readAvailable(bytes);
        if (count != 0 or bytes.len == 0) return count;
        uart.waitReadable();
        return uart.readAvailable(bytes);
    }

    pub fn copyToUser(self: *Window, address: u64, source: []const u8, requested: usize) !void {
        if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
        if (source.len > requested) return error.InvalidCopyLength;
        const plan = try span.planAccess(self.pages[0..self.count], address, requested, .to_user);
        // Verificar la petición completa antes de escribir un solo byte,
        // incluso si EOF limita la longitud efectiva de la transferencia.
        for (plan.chunks[0..plan.count]) |chunk| try self.validatePage(chunk.page, true);
        var copied: usize = 0;
        for (plan.chunks[0..plan.count]) |chunk| {
            const n = @min(chunk.len, source.len - copied);
            const dest: [*]u8 = @ptrFromInt(chunk.page.pa + chunk.offset);
            @memcpy(dest[0..n], source[copied..][0..n]);
            copied += n;
        }
        if (copied != source.len) unreachable;
    }

    pub fn ticks(_: *Window) u64 {
        return timer.clockTicks();
    }

    pub fn writeConsole(_: *Window, bytes: []const u8) usize {
        return uart.writeBounded(bytes);
    }
};

/// ERET normal conserva PC/SPSR y todos los registros menos x0. Exit se
/// devuelve como accion al dueño del contexto; nunca toma PC de EL0.
pub const Files = struct { disk: *vfs.Store, table: *vfs.Table, shell: bool = false };

pub fn handle(frame: *Frame, window: *Window) !abi.Reply {
    if (frame.elr < 4 or !window.executable(frame.elr - 4)) return error.InvalidSyscallOrigin;
    return handleContext(frame, window, null);
}

/// El llamador ya comprobó window.executable(elr - 4) para distinguir SVC de
/// aborto; repetir aquí el recorrido de tablas duplicaba el coste de cada SVC.
pub fn handleContext(frame: *Frame, window: *Window, files: ?Files) !abi.Reply {
    if (!cpu.irqsMasked() or frame.slot != 8 or !protocol.userOrigin(frame.spsr) or
        frame.esr & ~@as(u64, 0xffff) != 0x56000000)
        return error.InvalidSyscallOrigin;
    const reply: abi.Reply = if (frame.esr & 0xffff == 0)
        if (files) |f| (if (options.shell and f.shell) abi.dispatchShell(frame.gpr[8], frame.gpr[0..6].*, window, f.disk, f.table) else
            abi.dispatchFiles(frame.gpr[8], frame.gpr[0..6].*, window, f.disk, f.table)) else
            abi.dispatch(frame.gpr[8], frame.gpr[0..6].*, window)
    else
        .{ .value = abi.errno.no_sys }; // no confundir con SVC privado
    switch (reply) {
        .value => |value| frame.gpr[0] = @bitCast(value),
        .exit_code, .exec => {},
    }
    return reply;
}
