//! MMU EL1 en QEMU virt; rama EL0 desmontable con barreras y TLBI.
const paging = @import("paging.zig");
const physical = @import("physical.zig");
const pmm = @import("pmm.zig");
const cpu = @import("../arch/aarch64/cpu.zig");
const exceptions = @import("../arch/aarch64/exceptions.zig");
const uart = @import("../drivers/pl011.zig");
const options = @import("boot_options");

extern var __kernel_start: u8;
extern var __rodata_start: u8;
extern var __data_start: u8;
extern var __kernel_end: u8;

const probe_alias = 0x80000000;
const marker: u64 = 0x4e41_4e4f_4d4d_5531;
pub var tables: paging.Builder = undefined;

/// Generación de los mapeos: cambia con cada operación que altera una hoja, una
/// rama o la propiedad de sus marcos. Una auditoría hecha en la generación
/// actual sigue siendo válida; ver audit.zig.
pub var epoch: u64 = 1;

const Storage = struct {
    budget: ?usize = null,
    pub fn alloc(self: *Storage) !u64 {
        if (self.budget) |*left| {
            if (left.* == 0) return error.OutOfMemory;
            left.* -= 1;
        }
        return physical.allocator.allocate() orelse error.OutOfMemory;
    }
    pub fn release(_: *Storage, pa: u64) void {
        physical.allocator.free(pa) catch unreachable;
    }
    pub fn table(_: *Storage, pa: u64) *paging.Table {
        return @ptrFromInt(pa);
    }
};

fn mapKernelRange(storage: *Storage, start: u64, end: u64, kind: paging.Kind) !void {
    if (start % paging.page_size != 0 or end % paging.page_size != 0 or end < start)
        return error.InvalidKernelBounds;
    var addr = start;
    while (addr < end) {
        const index = physical.allocator.indexOf(addr) orelse return error.KernelNotReserved;
        const limit = @min((end - addr) / paging.page_size, pagesToBlock(addr));
        const run = physical.allocator.uniformRun(index, @intCast(limit)) orelse return error.KernelNotReserved;
        if (!run.reserved) return error.KernelNotReserved;
        try tables.mapRun(storage, addr, addr, run.count, kind);
        addr += @as(u64, run.count) * paging.page_size;
    }
}

/// Páginas hasta la siguiente frontera de 2 MiB, es decir, de tabla L3.
fn pagesToBlock(addr: u64) u64 {
    return (paging.block_size - addr % paging.block_size) / paging.page_size;
}

fn blockIsAvailable(first: usize, base: u64, checks: *usize) bool {
    if (base % paging.block_size != 0) return false;
    const pages = paging.block_size / paging.page_size;
    return physical.allocator.unreservedRun(first, base, pages, options.boot_map_bitmap, options.boot_benchmark, checks);
}

fn mapRAM(storage: *Storage, checks: *usize) !void {
    var i: usize = 0;
    while (i < physical.allocator.total_pages) {
        const addr = physical.allocator.addressAt(i) orelse return error.InvalidPage;
        const run = physical.allocator.uniformRun(i, @intCast(pagesToBlock(addr))) orelse return error.InvalidPage;
        // La guarda DTB y todas las reservas reales quedan fuera. El kernel
        // se mapea explícitamente con permisos por sección, no como RAM libre.
        if (!run.reserved) {
            if (blockIsAvailable(i, addr, checks)) {
                try tables.map(storage, addr, addr, .block, .data);
                i += paging.block_size / paging.page_size;
                continue;
            }
            try tables.mapRun(storage, addr, addr, run.count, .data);
        }
        i += run.count;
    }
}

fn expectTranslation(va: u64, pa: u64) !u64 {
    const result = cpu.nano_translate_read(va);
    if (result & 1 != 0 or result & paging.address_mask != pa & paging.address_mask)
        return error.TranslationMismatch;
    return result;
}

fn printRegisters() void {
    uart.write("MMU: SCTLR=");
    uart.writeHex(cpu.nano_read_sctlr());
    uart.write(" TCR=");
    uart.writeHex(cpu.nano_read_tcr());
    uart.write(" MAIR=");
    uart.writeHex(cpu.nano_read_mair());
    uart.write(" TTBR0=");
    uart.writeHex(cpu.nano_read_ttbr0());
    uart.write("\n");
}

pub fn init(comptime probes: bool) !void {
    if (cpu.nano_read_sctlr() & ((1 << 0) | (1 << 2) | (1 << 12) | (1 << 25)) != 0)
        return error.UnexpectedInitialSCTLR;
    if ((cpu.nano_read_mmfr0() >> 28) & 0xf != 0) return error.No4KiBGranule;
    const start = @intFromPtr(&__kernel_start);
    const ro_start = @intFromPtr(&__rodata_start);
    const data_start = @intFromPtr(&__data_start);
    const end = @intFromPtr(&__kernel_end);
    // Las igualdades de símbolos alias son ASSERT del linker. Comparar
    // punteros a objetos extern distintos en Zig puede plegarse en LLVM.
    if (start >= ro_start or ro_start >= data_start or data_start >= end or
        (start | ro_start | data_start | end) & (paging.page_size - 1) != 0)
        return error.InvalidKernelBounds;
    uart.write("MMU: layout text=");
    uart.writeHex(start);
    uart.write(" rodata=");
    uart.writeHex(ro_start);
    uart.write(" data=");
    uart.writeHex(data_start);
    uart.write(" end=");
    uart.writeHex(end);
    uart.write("\n");

    const map_begin = if (options.boot_benchmark) cpu.nano_timer_counter() else 0;
    const before = physical.allocator.free_pages;
    var storage: Storage = .{};
    var enabled = false;
    const scratch = if (probes)
        physical.allocator.allocate() orelse return error.OutOfMemory
    else
        0;
    errdefer if (!enabled and probes) storage.release(scratch);
    try tables.init(&storage);
    errdefer if (!enabled) tables.deinit(&storage);

    try mapKernelRange(&storage, start, ro_start, .code);
    try mapKernelRange(&storage, ro_start, data_start, .rodata);
    try mapKernelRange(&storage, data_start, end, .data);
    var range_checks: usize = 0;
    try mapRAM(&storage, &range_checks);
    for (physical.mmio_pages) |addr| {
        try tables.map(&storage, addr, addr, .page, .device);
    }
    if (options.graphics or options.storage) {
        for (physical.graphics_mmio_pages) |addr| {
            try tables.map(&storage, addr, addr, .page, .device);
        }
    }
    if (probes) try tables.map(&storage, probe_alias, scratch, .page, .rodata);
    const map_ticks = if (options.boot_benchmark) cpu.nano_timer_counter() -% map_begin else 0;
    const cost = tables.table_count + @as(usize, if (probes) 1 else 0);
    if (before - physical.allocator.free_pages != cost) return error.PageAccounting;

    uart.write("MMU: root=");
    uart.writeHex(tables.root);
    uart.write(" tables=");
    uart.writeDecimal(tables.table_count);
    uart.write(" pages=");
    uart.writeDecimal(tables.pages);
    uart.write(" blocks=");
    uart.writeDecimal(tables.blocks);
    uart.write(" scratch=");
    uart.writeDecimal(if (probes) 1 else 0);
    uart.write(" free=");
    uart.writeDecimal(physical.allocator.free_pages);
    uart.write("\n");

    if (options.boot_benchmark) {
        uart.write(if (options.boot_map_bitmap) "BOOTMEM: range_backend=bitmap checks=" else "BOOTMEM: range_backend=page checks=");
        uart.writeDecimal(range_checks);
        uart.write("\nBOOTMEM: map_ticks=");
        uart.writeDecimal(map_ticks);
        uart.write(" freq=");
        uart.writeDecimal(cpu.nano_timer_frequency());
        uart.write("\n");
    }

    // Tras activar, ningún error puede devolver los marcos de tablas al PMM.
    cpu.nano_mmu_enable(tables.root, paging.mair, paging.tcr);
    enabled = true;
    if (cpu.nano_read_sctlr() & paging.sctlr_enabled != paging.sctlr_enabled or
        cpu.nano_read_tcr() != paging.tcr or cpu.nano_read_mair() != paging.mair or
        cpu.nano_read_ttbr0() != tables.root)
        return error.MMURegisters;
    printRegisters();
    _ = try expectTranslation(start, start);
    _ = try expectTranslation(data_start, data_start);
    _ = try expectTranslation(0x09000000, 0x09000000);
    if (cpu.nano_translate_read(physical.dtb_base) & 1 == 0) return error.DTBGuardMapped;
    uart.write("NANO_MMU_READY\n");

    if (probes) {
        // Verificar las hojas reales y AT, no solo el contador de páginas.
        var addr = physical.dtb_base;
        while (addr < start) : (addr += paging.page_size) {
            if (physical.allocator.state(addr) == .reserved) {
                if (cpu.nano_translate_read(addr) & 1 == 0) return error.BootReservationMapped;
            } else {
                if (!tables.isIdentityData(&storage, addr) or
                    cpu.nano_translate_write(addr) & 1 != 0 or
                    cpu.nano_translate_user_read(addr) & 1 == 0 or
                    cpu.nano_translate_user_write(addr) & 1 == 0)
                    return error.BootFramePermissions;
                _ = try expectTranslation(addr, addr);
            }
        }
        uart.write("BOOTMEM: mappings verified\n");
        const pa: *volatile u64 = @ptrFromInt(scratch);
        const alias: *volatile const u64 = @ptrFromInt(probe_alias);
        pa.* = marker;
        const par = try expectTranslation(probe_alias, scratch);
        if (alias.* != marker or probe_alias == scratch) return error.AliasRead;
        uart.write("MMU: alias=");
        uart.writeHex(probe_alias);
        uart.write(" physical=");
        uart.writeHex(scratch);
        uart.write(" PAR=");
        uart.writeHex(par);
        uart.write("\n");
        if (!exceptions.probeProtectedWrite(probe_alias, ~marker) or alias.* != marker or pa.* != marker)
            return error.AliasProtection;

        const ro_addr = @intFromPtr(&cpu.nano_mmu_ro_probe);
        const ro: *volatile const u64 = @ptrFromInt(ro_addr);
        if (ro_addr < ro_start or ro_addr >= data_start) return error.ProbeNotRodata;
        const original = ro.*;
        if (!exceptions.probeProtectedWrite(ro_addr, ~original) or ro.* != original)
            return error.RodataProtection;
        uart.write("MMU: rodata=");
        uart.writeHex(ro_addr);
        uart.write(" unchanged\nNANO_MMU_OK\n");
    }
}

/// Validar el mapeo de un marco de datos obtenido por un cliente del PMM, sin cambiar permisos.
pub fn isWritableIdentityFrame(pa: u64) bool {
    var storage: Storage = .{};
    if (pa % paging.page_size != 0 or !tables.isIdentityData(&storage, pa)) return false;
    _ = expectTranslation(pa, pa) catch return false;
    return true;
}

/// Ventana exclusiva L1[3]. El código debe ser una página RO/NX de kernel.
pub fn attachUser(code_pa: u64) !paging.UserBranch {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    var storage: Storage = .{};
    epoch += 1;
    const slot: *volatile u64 = &storage.table(tables.root)[paging.user_root_index];
    if (slot.* != 0) return error.UserWindowBusy;
    if (!tables.matchesPage(&storage, code_pa, code_pa, .rodata) or physical.allocator.state(code_pa) != .reserved)
        return error.InvalidUserCode;
    var branch = try paging.UserBranch.create(&storage, code_pa);
    errdefer branch.destroy(&storage);
    for (branch.frames) |pa| {
        if (!isWritableIdentityFrame(pa)) return error.InvalidUserFrameMapping;
    }
    // Invalid -> valid. Publicar descendientes ya inicializados antes de
    // invalidar traducciones negativas o antiguas y permitir ERET a EL0.
    cpu.nano_dsb();
    slot.* = branch.rootEntry();
    cpu.nano_sync_tlb();
    return branch;
}

/// Retirar acceso antes de reutilizar las páginas. Nunca llamar desde EL0/IRQ.
pub fn detachUser(branch: *paging.UserBranch) !void {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    var storage: Storage = .{};
    const slot: *volatile u64 = &storage.table(tables.root)[paging.user_root_index];
    if (branch.count != paging.user_frame_count or slot.* != branch.rootEntry())
        return error.InvalidUserWindow;
    epoch += 1;
    slot.* = 0;
    cpu.nano_sync_tlb();
    branch.destroy(&storage);
}

/// Recorre las tablas que la CPU está usando ahora, no las que deberían ser.
pub fn matchesUserPage(va: u64, pa: u64, kind: paging.Kind) bool {
    var storage: Storage = .{};
    return paging.Builder.matchesPageFrom(&storage, cpu.nano_read_ttbr0() & paging.root_mask, va, pa, kind);
}

pub fn identityPermissionStatus(pa: u64) !u64 {
    var storage: Storage = .{};
    const size = tables.mappedSize(&storage, pa) orelse return error.PageNotMapped;
    return if (size == .page) 0x0f else 0x0e;
}

/// La misma comprobación sobre un proceso que no está activo.
pub fn matchesProcessPage(branch: *const paging.ProcessBranch, va: u64, pa: u64, kind: paging.Kind) bool {
    if (branch.asid == 0) return false;
    var storage: Storage = .{};
    return paging.Builder.matchesPageFrom(&storage, @intFromPtr(&roots[branch.asid - 1]), va, pa, kind);
}

/// ¿Hay un espacio EL0 publicado? Un proceso, en TTBR0; la autoprueba, en la
/// raíz del kernel.
fn windowBusy() bool {
    var storage: Storage = .{};
    const slot: *const volatile u64 = &storage.table(tables.root)[paging.user_root_index];
    return cpu.nano_read_ttbr0() != tables.root or slot.* != 0;
}

/// Raíz L1 de cada proceso vivo: las entradas del kernel más su ventana EL0. La
/// posición decide el ASID (posición + 1; el 0 es del kernel). Con cuatro
/// procesos como máximo no hay que reciclar ASID ni repartir generaciones: uno
/// se libera ya invalidado y nunca se asigna con entradas viejas en el TLB.
const max_spaces = 4;
const Root = extern struct { entries: [paging.root_entries]u64 align(64) };
var roots: [max_spaces]Root = undefined;
var spaces: u8 = 0;

fn acquireSpace(branch: *paging.ProcessBranch) !void {
    const free = @ctz(~spaces);
    if (free >= max_spaces) return error.NoAddressSpace;
    var storage: Storage = .{};
    // Las entradas L1 del kernel no cambian después de encender la MMU.
    roots[free].entries = storage.table(tables.root)[0..paging.root_entries].*;
    roots[free].entries[paging.user_root_index] = branch.rootEntry();
    spaces |= @as(u8, 1) << @intCast(free);
    branch.asid = free + 1;
}

fn releaseSpace(branch: *paging.ProcessBranch) void {
    if (branch.asid == 0) return;
    roots[branch.asid - 1].entries[paging.user_root_index] = 0;
    cpu.nano_sync_tlb_asid(branch.asid);
    spaces &= ~(@as(u8, 1) << @intCast(branch.asid - 1));
    branch.asid = 0;
}

fn spaceOf(branch: *const paging.ProcessBranch) u64 {
    return @intFromPtr(&roots[branch.asid - 1]) | @as(u64, branch.asid) << 48;
}

pub fn prepareProcess(branch: *paging.ProcessBranch, specs: []const paging.PageSpec, budget: ?usize) !void {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    var storage: Storage = .{ .budget = budget };
    if (windowBusy()) return error.UserWindowBusy;
    epoch += 1;
    branch.asid = 0;
    try branch.createInto(&storage, specs);
    errdefer branch.destroy(&storage);
    for (branch.frames[0..branch.frame_count]) |pa| {
        if (physical.allocator.state(pa) != .allocated or !isWritableIdentityFrame(pa))
            return error.InvalidProcessFrame;
    }
    try acquireSpace(branch);
}

/// BBM de una hoja ya activa; no se divide un bloque de 2 MiB en este hito.
/// La hoja es global: basta invalidar su VA. La entrada nueva sustituye a una
/// inválida, que la arquitectura no permite cachear, y solo necesita publicarse.
fn changeIdentity(pa: u64, old: paging.Kind, new: paging.Kind) !void {
    var storage: Storage = .{};
    const slot: *volatile u64 = tables.identityPageSlot(&storage, pa, old) orelse return error.IdentityLeafRequired;
    const desc = try paging.descriptor(pa, .page, new);
    epoch += 1;
    slot.* = 0;
    cpu.nano_sync_tlb_page(pa);
    slot.* = desc;
    cpu.nano_sync_new_mapping();
}

/// Solo se presta .rodata del kernel, que ya no tiene ningún alias escribible.
pub fn isKernelRodata(pa: u64) bool {
    return pa >= @intFromPtr(&__rodata_start) and pa < @intFromPtr(&__data_start);
}

fn unseal(branch: *paging.ProcessBranch) void {
    for (branch.mappings[0..branch.count]) |*mapping| {
        if (mapping.sealed) {
            if (!mapping.borrowed) changeIdentity(mapping.pa, .rodata, .data) catch unreachable;
            mapping.sealed = false;
        }
    }
}

/// Todas las páginas deben estar copiadas y la rama desconectada.
/// Sellar los alias de las hojas RX/RO para no tener PA escribibles mientras
/// el usuario las usa. Si falta una hoja de identidad, revertir todo.
pub fn sealProcess(branch: *paging.ProcessBranch) !void {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    if (windowBusy() or !branch.complete())
        return error.InvalidProcessBranch;
    errdefer unseal(branch);
    for (branch.mappings[0..branch.count]) |*mapping| {
        if (mapping.kind != .user_data) {
            if (mapping.sealed) return error.AlreadySealed;
            if (mapping.kind == .user_code) cpu.nano_sync_instruction_page(mapping.pa);
            if (mapping.borrowed) {
                if (!isKernelRodata(mapping.pa) or !matchesUserPage(mapping.pa, mapping.pa, .rodata)) return error.BorrowedPageOutside;
            } else try changeIdentity(mapping.pa, .data, .rodata);
            mapping.sealed = true;
            if (cpu.nano_translate_write(mapping.pa) & 1 == 0) return error.IdentityStillWritable;
        }
    }
}

/// Publicar solo una rama preparada y sellada: cargar su raíz y su ASID. Sin
/// TLBI ni entradas inválidas intermedias, y al volver a un proceso sus
/// traducciones pueden seguir en el TLB.
pub fn activateProcess(branch: *const paging.ProcessBranch) !void {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    if (windowBusy() or branch.asid == 0 or !branch.complete() or
        roots[branch.asid - 1].entries[paging.user_root_index] != branch.rootEntry()) return error.InvalidProcessBranch;
    for (branch.mappings[0..branch.count]) |mapping| {
        if (mapping.kind != .user_data and !mapping.sealed) return error.UnsealedProcess;
    }
    cpu.nano_switch_space(spaceOf(branch));
}

/// De un proceso activo a otro con una sola escritura de TTBR0. El llamador
/// garantiza que `to` ya se activó y auditó con los mapeos actuales (epoch).
pub fn switchProcess(from: *const paging.ProcessBranch, to: *const paging.ProcessBranch) bool {
    if (from.asid == 0 or to.asid == 0 or cpu.nano_read_ttbr0() != spaceOf(from) or
        roots[to.asid - 1].entries[paging.user_root_index] != to.rootEntry()) return false;
    cpu.nano_switch_space(spaceOf(to));
    return true;
}

pub fn publishProcess(branch: *paging.ProcessBranch) !void {
    try sealProcess(branch);
    errdefer unseal(branch);
    try activateProcess(branch);
}

pub fn deactivateProcess(branch: *const paging.ProcessBranch) !void {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    if (branch.asid == 0 or cpu.nano_read_ttbr0() != spaceOf(branch)) return error.InvalidProcessBranch;
    // Con la raíz del kernel, la ventana EL0 no existe: nada puede usar las
    // traducciones que queden bajo el ASID del proceso.
    cpu.nano_switch_space(tables.root);
}

/// Retirada transaccional desde EL1, nunca desde el manejador de excepción.
pub fn detachProcess(branch: *paging.ProcessBranch) !void {
    try deactivateProcess(branch);
    discardProcess(branch);
}

/// Hoja compartida opcional no poseída por ProcessBranch; la sesión IPC
/// es dueña del marco y lo revoca antes de liberar. No forma parte de Window.
pub const shared_va: u64 = paging.process_guard_va - paging.page_size;
pub fn mapShared(branch: *const paging.ProcessBranch, pa: u64, writable: bool) !void {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    var storage: Storage = .{};
    if (windowBusy() or branch.frame_count < 2 or
        physical.allocator.state(pa) != .allocated or !isWritableIdentityFrame(pa))
        return error.InvalidSharedFrame;
    for (branch.frames[0..branch.frame_count]) |frame| {
        if (pa == frame) return error.SharedOwnedFrame;
    }
    const slot = &storage.table(branch.frames[1])[(shared_va >> 12) & 511];
    if (slot.* != 0) return error.SharedMappingConflict;
    epoch += 1;
    slot.* = try paging.descriptor(pa, .page, if (writable) .user_data else .user_rodata);
}

pub fn unmapShared(branch: *const paging.ProcessBranch, pa: u64, writable: bool) !void {
    if (!cpu.irqsMasked()) return error.IrqMustBeMasked;
    var storage: Storage = .{};
    if (windowBusy() or branch.frame_count < 2) return error.InvalidSharedFrame;
    const slot = &storage.table(branch.frames[1])[(shared_va >> 12) & 511];
    if (slot.* != try paging.descriptor(pa, .page, if (writable) .user_data else .user_rodata))
        return error.InvalidSharedFrame;
    epoch += 1;
    slot.* = 0;
    cpu.nano_sync_tlb_asid(branch.asid);
}

pub fn discardProcess(branch: *paging.ProcessBranch) void {
    // Solo rama no publicada (también tras error de publishProcess).
    var storage: Storage = .{};
    epoch += 1;
    // Antes de limpiar y devolver los marcos: ninguna traducción los alcanza ya.
    releaseSpace(branch);
    unseal(branch);
    branch.destroy(&storage);
}
