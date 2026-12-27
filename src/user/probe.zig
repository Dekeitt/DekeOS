//! EL0 controlado: no scheduler de procesos ni ABI de aplicaciones todavía.
const paging = @import("../memory/paging.zig");
const virtual = @import("../memory/virtual.zig");
const physical = @import("../memory/physical.zig");
const cpu = @import("../arch/aarch64/cpu.zig");
const Frame = @import("../arch/aarch64/context.zig").Frame;
const uart = @import("../drivers/pl011.zig");
const timer = @import("../drivers/generic_timer.zig");
const scheduler = @import("../scheduler/kernel.zig");
const protocol = @import("protocol.zig");

extern const nano_user_page: u8;
extern const nano_user_page_end: u8;
extern const nano_user_program_end: u8;
extern const nano_user_kernel_read: u8;
extern const nano_user_kernel_write: u8;
extern const nano_user_mmio_read: u8;
extern const nano_user_code_write: u8;
extern const nano_user_after_nx: u8;
extern const nano_user_guard_read: u8;
extern const nano_user_alias_read: u8;
extern const nano_user_wait: u8;
extern const nano_user_after_svc: u8;
extern fn nano_enter_user(u64, u64, u64, u64, u64, u64, u64, u64) u64;
extern fn nano_user_return() void;
extern var __kernel_start: u8;
extern var __rodata_start: u8;
extern var __data_start: u8;

const code_va = paging.user_code_va;
const data_va = paging.user_data_va;
const stack_va = paging.user_stack_va;
const stack_top = paging.user_stack_top;
const guard_va = paging.user_guard_va;
const mmio: u64 = 0x0800_0004; // GICD_TYPER, solo lectura si fallara el permiso.
const value: u64 = 0x6e41;
const sentinel: u64 = 0x4e41_4e4f_454c_3037;
var kernel_sentinel: u64 = sentinel;
var armed: bool = false;
var phase: usize = 0;
var irq_count: u64 = 0;
var finished: bool = false;
var data_pa: u64 = 0;
var stack_pa: u64 = 0;
var alias_status: u64 = 0;
const fault_count = 7;

fn flag() *volatile bool {
    return &armed;
}

fn userPC(label: *const u8) u64 {
    return code_va + (@intFromPtr(label) - @intFromPtr(&nano_user_page));
}

fn kernelCell() *volatile u64 {
    return &kernel_sentinel;
}

fn dataCells() *volatile paging.Table {
    return @ptrFromInt(data_pa);
}

fn stackCells() *volatile paging.Table {
    return @ptrFromInt(stack_pa);
}

fn expectedFault(step: usize) protocol.Fault {
    const kernel_address = @intFromPtr(kernelCell());
    return switch (step) {
        0 => .{ .pc = userPC(&nano_user_kernel_read), .far = kernel_address, .next_pc = userPC(&nano_user_kernel_write), .ec = 0x24, .status = 0x0f },
        1 => .{ .pc = userPC(&nano_user_kernel_write), .far = kernel_address, .next_pc = userPC(&nano_user_mmio_read), .ec = 0x24, .status = 0x0f, .write = true },
        2 => .{ .pc = userPC(&nano_user_mmio_read), .far = mmio, .next_pc = userPC(&nano_user_code_write), .ec = 0x24, .status = 0x0f },
        3 => .{ .pc = userPC(&nano_user_code_write), .far = code_va, .next_pc = userPC(&nano_user_code_write) + 4, .ec = 0x24, .status = 0x0f, .write = true },
        4 => .{ .pc = data_va, .far = data_va, .next_pc = userPC(&nano_user_after_nx), .ec = 0x20, .status = 0x0f },
        5 => .{ .pc = userPC(&nano_user_guard_read), .far = guard_va, .next_pc = userPC(&nano_user_alias_read), .ec = 0x24, .status = 0x07 },
        6 => .{ .pc = userPC(&nano_user_alias_read), .far = data_pa, .next_pc = userPC(&nano_user_wait), .ec = 0x24, .status = alias_status },
        else => unreachable,
    };
}

fn diagnostic(prefix: []const u8, frame: *const Frame) void {
    uart.write(prefix);
    uart.write(" slot=");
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

fn validOrigin(frame: *const Frame) bool {
    const sp0 = cpu.nano_read_sp_el0();
    return flag().* and !finished and protocol.userOrigin(frame.spsr) and
        sp0 >= stack_va + 16 and sp0 <= stack_top and sp0 % 16 == 0;
}

/// V8: fallos esperados con ESR/FAR/ELR exactos o SVC privado de fin.
/// Ningún otro fallo se reanuda ni se cambia de privilegio por dirección del usuario.
pub fn onSync(frame: *Frame) !void {
    if (frame.slot != 8 or !validOrigin(frame)) return error.InvalidEL0Origin;
    if (phase < fault_count) {
        const expected = expectedFault(phase);
        if (!expected.matches(frame.esr, frame.elr, frame.far, frame.spsr)) return error.UnexpectedEL0Fault;
        uart.write("USER: fault step=");
        uart.writeDecimal(phase + 1);
        diagnostic("", frame);
        frame.elr = expected.next_pc;
        phase += 1;
        return;
    }
    if (!protocol.complete(frame.esr, frame.elr, userPC(&nano_user_after_svc), frame.spsr, phase, fault_count, irq_count) or
        cpu.nano_read_sp_el0() != stack_top or frame.gpr[0] != data_va or frame.gpr[6] != value or
        dataCells()[0] != value or dataCells()[1] != 1 or stackCells()[510] != value or kernelCell().* != sentinel)
        return error.InvalidEL0Completion;
    diagnostic("USER: SVC", frame);
    finished = true;
    // Regreso a un PC constante del kernel, EL1h y todas las máscaras puestas.
    // El puente restaura el estado ABI de boot desde SP_EL1, nunca desde EL0.
    frame.elr = @intFromPtr(&nano_user_return);
    frame.spsr = 0x3c5;
}

/// V9: IRQ real de CNTP completada por GIC antes de llamar aquí. Mismo frame,
/// no scheduler de EL0; los otros hilos EL1 ya fueron retirados.
pub fn onIrq(frame: *const Frame) !void {
    if (frame.slot != 9 or !validOrigin(frame) or frame.elr < code_va or
        frame.elr >= userPC(&nano_user_program_end)) return error.InvalidEL0Irq;
    irq_count += 1;
    const wait = userPC(&nano_user_wait);
    if (phase == fault_count and (frame.elr == wait or frame.elr == wait + 4)) {
        dataCells()[1] = 1;
    }
}

fn expectUser(va: u64, pa: u64, writable: bool) !void {
    const read = cpu.nano_translate_user_read(va);
    const write = cpu.nano_translate_user_write(va);
    if (read & 1 != 0 or read & paging.address_mask != pa or
        (if (writable) write & 1 != 0 or write & paging.address_mask != pa else write & 1 == 0))
        return error.UserTranslationMismatch;
}

fn expectDenied(va: u64) !void {
    if (cpu.nano_translate_user_read(va) & 1 == 0 or cpu.nano_translate_user_write(va) & 1 == 0)
        return error.UserAccessUnexpectedlyAllowed;
}

fn checkMaps(code_pa: u64) !void {
    if (!virtual.matchesUserPage(code_va, code_pa, .user_code) or
        !virtual.matchesUserPage(data_va, data_pa, .user_data) or
        !virtual.matchesUserPage(stack_va, stack_pa, .user_data))
        return error.UserDescriptors;
    try expectUser(code_va, code_pa, false);
    try expectUser(data_va, data_pa, true);
    try expectUser(stack_va, stack_pa, true);
    for ([_]u64{ guard_va, data_va + paging.page_size, stack_top, code_pa, data_pa, stack_pa,
        @intFromPtr(&__kernel_start), @intFromPtr(&__rodata_start), @intFromPtr(&__data_start),
        @intFromPtr(kernelCell()), 0x08000000, 0x08010000, 0x09000000 }) |va|
        try expectDenied(va);
}

pub fn run() !void {
    if (!cpu.irqsMasked() or cpu.nano_read_current_el() != 1 or scheduler.current() != 0 or
        scheduler.thread(1).state != .empty or scheduler.thread(2).state != .empty)
        return error.InvalidEL0Entry;
    const code_pa = @intFromPtr(&nano_user_page);
    if (code_pa % paging.page_size != 0 or @intFromPtr(&nano_user_page_end) - code_pa != paging.page_size or
        userPC(&nano_user_program_end) > code_va + paging.page_size)
        return error.UserCodePage;
    const first_word: *const volatile u64 = @ptrFromInt(code_pa);
    const original = first_word.*;
    const initial = physical.allocator.free_pages;
    const original_sp = cpu.nano_read_sp_el0();
    var branch = try virtual.attachUser(code_pa);
    var attached = true;
    defer if (attached) virtual.detachUser(&branch) catch unreachable;
    data_pa = branch.dataPA();
    stack_pa = branch.stackPA();
    alias_status = try virtual.identityPermissionStatus(data_pa);
    if (physical.allocator.free_pages + paging.user_frame_count != initial or data_pa == stack_pa)
        return error.UserPageAccounting;
    try checkMaps(code_pa);
    for (0..512) |i| {
        if (dataCells()[i] != 0 or stackCells()[i] != 0) return error.UserDataNotZero;
    }

    uart.write("USER: map code=");
    uart.writeHex(code_va);
    uart.write(" code_pa=");
    uart.writeHex(code_pa);
    uart.write(" data=");
    uart.writeHex(data_va);
    uart.write(" data_pa=");
    uart.writeHex(data_pa);
    uart.write(" stack=");
    uart.writeHex(stack_va);
    uart.write(" stack_pa=");
    uart.writeHex(stack_pa);
    uart.write(" frames=");
    uart.writeDecimal(paging.user_frame_count);
    uart.write(" free=");
    uart.writeDecimal(physical.allocator.free_pages);
    uart.write("\nUSER: targets kernel=");
    uart.writeHex(@intFromPtr(kernelCell()));
    uart.write(" mmio=");
    uart.writeHex(mmio);
    uart.write(" guard=");
    uart.writeHex(guard_va);
    uart.write("\nNANO_USER_READY\n");

    phase = 0;
    irq_count = 0;
    finished = false;
    flag().* = true;
    const ticks_before = timer.ticks();
    const returned = nano_enter_user(code_va, stack_top, data_va, @intFromPtr(kernelCell()), mmio, code_va, guard_va, data_pa);
    flag().* = false;
    if (returned != 1 or !finished or phase != fault_count or irq_count == 0 or
        timer.ticks() -% ticks_before != irq_count or cpu.nano_read_current_el() != 1 or
        !cpu.irqsMasked() or cpu.nano_read_sp_el0() != original_sp or
        first_word.* != original or kernelCell().* != sentinel or
        dataCells()[0] != value or stackCells()[510] != value)
        return error.EL0ReturnFailed;

    try virtual.detachUser(&branch);
    attached = false;
    if (physical.allocator.free_pages != initial or virtual.matchesUserPage(code_va, code_pa, .user_code))
        return error.UserPageLeak;
    for ([_]u64{code_va, data_va, stack_va}) |va| {
        try expectDenied(va);
        if (cpu.nano_translate_read(va) & 1 == 0) return error.UserWindowStillMapped;
    }
    uart.write("USER: return el=1 faults=");
    uart.writeDecimal(phase);
    uart.write(" irq=");
    uart.writeDecimal(irq_count);
    uart.write(" data=");
    uart.writeDecimal(value);
    uart.write(" restored=");
    uart.writeDecimal(physical.allocator.free_pages);
    uart.write(" unmapped=3\nNANO_USER_OK\n");
    data_pa = 0;
    stack_pa = 0;
}
