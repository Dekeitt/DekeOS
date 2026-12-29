//! Frontera explícita entre las operaciones privilegiadas AArch64 y Zig.

pub extern fn nano_install_vectors() u64;
pub extern fn nano_mask_all() void;
pub extern fn nano_enable_irq() void;
pub extern fn nano_dsb() void;
pub extern fn nano_wait_irq() void;
pub extern fn nano_wait_event() void;
pub extern fn nano_timer_counter() u64;
pub extern fn nano_timer_frequency() u64;
pub extern fn nano_timer_disable() void;
pub extern fn nano_timer_program(ticks: u64) void;
pub extern fn nano_timer_program_absolute(deadline: u64) void;
pub extern fn nano_timer_control() u64;
pub extern fn nano_exception_probe() u64;
pub extern fn nano_test_brk() void;

pub extern fn nano_mmu_enable(root: u64, mair: u64, tcr: u64, window: u64) void;
pub extern fn nano_read_sctlr() u64;
pub extern fn nano_read_tcr() u64;
pub extern fn nano_read_mair() u64;
pub extern fn nano_read_ttbr0() u64;
pub extern fn nano_read_ttbr1() u64;
pub extern fn nano_read_mmfr0() u64;
pub extern fn nano_translate_read(va: u64) u64;
pub extern fn nano_protected_write(va: u64, value: u64) void;
pub extern fn nano_test_store() void;
pub extern const nano_mmu_ro_probe: u64;

/// En línea: se consulta varias veces en cada SVC.
pub inline fn irqsMasked() bool {
    return asm volatile ("mrs %[daif], daif"
        : [daif] "=r" (-> u64),
    ) & (1 << 7) != 0;
}

pub extern fn nano_sync_tlb() void;
pub extern fn nano_sync_tlb_asid(asid: u64) void;
pub extern fn nano_switch_space(ttbr: u64) void;
pub extern fn nano_sync_tlb_page(va: u64) void;
pub extern fn nano_sync_new_mapping() void;
pub extern fn nano_translate_user_read(va: u64) u64;
pub extern fn nano_translate_user_write(va: u64) u64;
pub extern fn nano_read_sp_el0() u64;
pub extern fn nano_write_sp_el0(sp: u64) void;
pub extern fn nano_read_current_el() u64;
pub extern fn nano_translate_write(va: u64) u64;
pub extern fn nano_sync_instruction_page(pa: u64) void;
pub extern fn nano_read_sp() u64;
