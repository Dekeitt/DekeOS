//! Alias del transporte Block, con una instancia de IRQ independiente.
const endpoint = @import("virtio_irq.zig").block;
pub const start = endpoint.start;
pub const stop = endpoint.stop;
pub const onInterrupt = endpoint.onInterrupt;
pub const count = endpoint.count;
pub const configChanged = endpoint.configChanged;
pub const report = endpoint.report;
