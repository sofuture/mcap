// CRC32 implementation for MCAP
// MCAP uses CRC32 with IEEE polynomial

const std = @import("std");

/// Compute CRC32 checksum using IEEE polynomial
pub fn hash(data: []const u8) u32 {
    return std.hash.Crc32.hash(data);
}

/// Incremental CRC32 computation
pub const Crc32 = struct {
    state: u32 = 0xFFFFFFFF,

    pub fn update(self: *Crc32, data: []const u8) void {
        for (data) |byte| {
            const index = @as(u8, @truncate(self.state)) ^ byte;
            self.state = (self.state >> 8) ^ crc32_table[index];
        }
    }

    pub fn finalize(self: Crc32) u32 {
        return ~self.state;
    }
};

// CRC32 lookup table (IEEE polynomial 0xEDB88320)
const crc32_table = blk: {
    @setEvalBranchQuota(10000);
    var table: [256]u32 = undefined;
    for (&table, 0..) |*entry, i| {
        var crc: u32 = @intCast(i);
        var j: u32 = 0;
        while (j < 8) : (j += 1) {
            if (crc & 1 != 0) {
                crc = (crc >> 1) ^ 0xEDB88320;
            } else {
                crc = crc >> 1;
            }
        }
        entry.* = crc;
    }
    break :blk table;
};

test "crc32 basic" {
    const data = "hello world";
    const result = hash(data);
    try std.testing.expect(result != 0);
}

test "crc32 incremental" {
    var crc = Crc32{};
    crc.update("hello ");
    crc.update("world");
    const result = crc.finalize();
    try std.testing.expect(result != 0);
}
