//! Frontera explícita entre las operaciones privilegiadas AArch64 y Zig.

pub extern fn nano_install_vectors() u64;
pub extern fn nano_mask_all() void;
pub extern fn nano_enable_irq() void;
pub extern fn nano_dsb() void;
pub extern fn nano_wait_irq() void;
pub extern fn nano_wait_event() void;
pub extern fn nano_timer_frequency() u64;
pub extern fn nano_timer_disable() void;
pub extern fn nano_timer_program(ticks: u64) void;
pub extern fn nano_timer_control() u64;
pub extern fn nano_exception_probe() u64;
pub extern fn nano_test_brk() void;
