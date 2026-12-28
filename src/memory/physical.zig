//! Integración del DTB y el PMM en el perfil QEMU virt sin MMU.
const fdt = @import("fdt.zig");
const region = @import("region.zig");
const pmm = @import("pmm.zig");
const uart = @import("../drivers/pl011.zig");
const options = @import("boot_options");

const dtb_base: u64 = 0x40000000;
const kernel_base: u64 = 0x40100000;
pub const mmio_pages = [_]u64{ 0x08000000, 0x08010000, 0x09000000 };
// QEMU virt-8.2: 32 transportes MMIO de 0x200 B cada uno.
pub const graphics_mmio_pages = [_]u64{ 0x0a000000, 0x0a001000, 0x0a002000, 0x0a003000 };
extern var __kernel_start: u8;
extern var __kernel_end: u8;
pub var virtio_routes: fdt.VirtioRoutes = undefined;
pub var allocator: pmm.Allocator = undefined;

pub fn init() !void {
    const start = @intFromPtr(&__kernel_start);
    const end = @intFromPtr(&__kernel_end);
    if (start != kernel_base or end <= start) return error.InvalidKernelBounds;
    const ptr: [*]const u8 = @ptrFromInt(dtb_base);
    var map: region.MemoryMap = undefined;
    try fdt.parse(ptr[0..kernel_base - dtb_base], &map);
    if (options.input_irq or options.block_irq or options.gpu_irq) virtio_routes = try fdt.virtioRoutes(ptr[0..map.dtb_size]);
    const boot = region.Range{ .start = dtb_base, .size = end - dtb_base };
    if (!map.contains(boot)) return error.BootOutsideRAM;
    // No remapear una reserva del firmware como código/datos del kernel.
    // El DTB y el resto de reservas quedan sin traducción en el hito 04.
    for (map.reservedRanges()) |r| {
        const top = try r.end();
        if (r.start < end and top > start) return error.KernelOverlapsReservation;
        // Incluso una reserva fuera de RAM puede vetar una página de MMIO.
        for (mmio_pages) |addr| {
            if (r.start < addr + pmm.page_size and top > addr)
                return error.MMIOOverlapsReservation;
        }
        if (options.graphics or options.storage) {
            for (graphics_mmio_pages) |addr| {
                if (r.start < addr + pmm.page_size and top > addr) return error.MMIOOverlapsReservation;
            }
        }
    }
    try map.addReserved(boot);
    try allocator.init(map.ramRanges(), map.reservedRanges());

    uart.write("DTB: size=");
    uart.writeDecimal(map.dtb_size);
    uart.write(" ram_regions=");
    uart.writeDecimal(map.ram_count);
    uart.write(" reserved_regions=");
    uart.writeDecimal(map.reserved_count);
    uart.write("\nPMM: total=");
    uart.writeDecimal(allocator.total_pages);
    uart.write(" reserved=");
    uart.writeDecimal(allocator.reserved_pages);
    uart.write(" free=");
    uart.writeDecimal(allocator.free_pages);
    uart.write(" bitmap=");
    uart.writeDecimal(allocator.bitmapBytes());
    uart.write(" capacity=");
    uart.writeDecimal(pmm.Allocator.storageBytes());
    uart.write("\n");

    if (allocator.state(dtb_base) != .reserved or
        allocator.state((end - 1) & ~(pmm.page_size - 1)) != .reserved)
        return error.BootNotReserved;
    uart.write("NANO_PMM_READY\n");
}

pub fn probe() !void {
    const end = @intFromPtr(&__kernel_end);
    const initial = allocator.free_pages;
    const a = allocator.allocate() orelse return error.NotEnoughMemory;
    const b = allocator.allocate() orelse return error.NotEnoughMemory;
    if (a == b or a < end or b < end or allocator.state(a) != .allocated or
        allocator.state(b) != .allocated) return error.InvalidAllocation;
    const pa: *volatile u64 = @ptrFromInt(a);
    const pb: *volatile u64 = @ptrFromInt(b);
    pa.* = 0x4e41_4e4f_5041_4745;
    pb.* = 0x1234_5678_90ab_cdef;
    if (pa.* != 0x4e41_4e4f_5041_4745 or pb.* != 0x1234_5678_90ab_cdef)
        return error.PageReadWrite;
    try allocator.free(a);
    if (allocator.free(a)) |_| { return error.DoubleFreeAccepted; } else |err| {
        if (err != error.DoubleFree) return err;
    }
    if (allocator.allocate() != a) return error.ReuseFailed;
    if (allocator.free(dtb_base)) |_| { return error.ReservedFreeAccepted; } else |err| {
        if (err != error.ReservedPage) return err;
    }
    if (allocator.free(a + 1)) |_| { return error.UnalignedFreeAccepted; } else |err| {
        if (err != error.Unaligned) return err;
    }
    if (allocator.free(0x09000000)) |_| { return error.MMIOFreeAccepted; } else |err| {
        if (err != error.OutsideMemory) return err;
    }
    // Agotar todas las páginas y devolverlas, sin guardar una lista adicional.
    var acquired: usize = 2;
    while (allocator.allocate()) |addr| {
        if (addr < end or allocator.state(addr) != .allocated or acquired >= initial)
            return error.InvalidAllocation;
        acquired += 1;
    }
    if (acquired != initial or allocator.free_pages != 0) return error.ExhaustionFailed;
    for (0..allocator.total_pages) |i| {
        const addr = allocator.addressAt(i) orelse return error.InvalidIndex;
        if (allocator.state(addr) == .allocated) try allocator.free(addr);
    }
    if (allocator.free_pages != initial) return error.RecoveryFailed;
    uart.write("PMM: probe_pages=");
    uart.writeDecimal(acquired);
    uart.write(" restored=");
    uart.writeDecimal(allocator.free_pages);
    uart.write("\nNANO_PMM_OK\n");
}
