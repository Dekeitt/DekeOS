//! Sondeo de entradaVirtIO con WFI al estar ocioso.
const cpu = @import("../arch/aarch64/cpu.zig");
const input = @import("../drivers/virtio_input.zig");
pub fn waitEvent(keyboard: *input.Input, mouse: *input.Input, prefer_mouse: *bool) !u64 {
    // IRQ solo del reloj; never spin while idle. Keyboard SYN no altera el ratón.
    cpu.nano_enable_irq();
    defer cpu.nano_mask_all();
    while (true) {
        for (0..2) |i| {
            const is_mouse = if (i == 0) prefer_mouse.* else !prefer_mouse.*;
            const device = if (is_mouse) mouse else keyboard;
            if (try device.poll()) |event| {
                prefer_mouse.* = !is_mouse;
                if ((is_mouse and (event.kind == 0 or event.kind == 2 or (event.kind == 1 and event.code == 272))) or
                    (!is_mouse and event.kind == 1 and event.code < 256))
                    return (@as(u64, event.kind) << 48) | (@as(u64, event.code) << 32) | @as(u32, @bitCast(event.value));
            }
        }
        cpu.nano_wait_irq();
    }
}
