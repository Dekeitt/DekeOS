//! Rangos físicos de bytes, extremo superior exclusivo.

pub const Range = struct {
    start: u64,
    size: u64,

    pub fn end(self: Range) error{AddressOverflow}!u64 {
        const result = @addWithOverflow(self.start, self.size);
        if (result[1] != 0) return error.AddressOverflow;
        return result[0];
    }
};

pub const max_ram_regions = 16;
pub const max_reserved_regions = 32;

pub const MemoryMap = struct {
    ram: [max_ram_regions]Range = undefined,
    reserved: [max_reserved_regions]Range = undefined,
    ram_count: usize = 0,
    reserved_count: usize = 0,
    dtb_size: usize = 0,
    /// `-append frame-log`: una línea serie por fotograma, para pruebas.
    frame_log: bool = false,

    pub fn ramRanges(self: *const MemoryMap) []const Range {
        return self.ram[0..self.ram_count];
    }

    pub fn reservedRanges(self: *const MemoryMap) []const Range {
        return self.reserved[0..self.reserved_count];
    }

    pub fn addRam(self: *MemoryMap, value: Range) !void {
        if (value.size == 0) return error.EmptyRange;
        _ = try value.end();
        if (self.ram_count == self.ram.len) return error.TooManyRegions;
        self.ram[self.ram_count] = value;
        self.ram_count += 1;
    }

    pub fn addReserved(self: *MemoryMap, value: Range) !void {
        if (value.size == 0) return error.EmptyRange;
        _ = try value.end();
        if (self.reserved_count == self.reserved.len) return error.TooManyRegions;
        self.reserved[self.reserved_count] = value;
        self.reserved_count += 1;
    }

    /// Basta con una región que cubra íntegramente el intervalo de arranque.
    pub fn contains(self: *const MemoryMap, value: Range) bool {
        const top = value.end() catch return false;
        for (self.ramRanges()) |r| {
            const end = r.end() catch return false;
            if (value.start >= r.start and top <= end) return true;
        }
        return false;
    }
};
