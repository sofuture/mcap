// Chunk decompression utilities
// Based on rust/src/sans_io/decompressor.rs

const std = @import("std");
const Allocator = std.mem.Allocator;
const compression_module = @import("../compression/compression.zig");

pub const DecompressError = error{
    UnsupportedCompression,
    DecompressionFailed,
    OutOfMemory,
    InvalidCompression,
};

/// Decompress chunk data based on compression type
pub fn decompress(
    allocator: Allocator,
    compression_str: []const u8,
    compressed_data: []const u8,
    expected_size: u64,
) DecompressError![]u8 {
    // Handle uncompressed case
    if (compression_str.len == 0 or std.mem.eql(u8, compression_str, "")) {
        return allocator.dupe(u8, compressed_data) catch return error.OutOfMemory;
    }

    // Determine compression type
    const comp_type = compression_module.Compression.fromString(compression_str) catch {
        return error.UnsupportedCompression;
    };

    // Decompress using the appropriate algorithm
    return compression_module.decompress(allocator, comp_type, compressed_data, expected_size) catch |err| {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.UnsupportedCompression => error.UnsupportedCompression,
            else => error.DecompressionFailed,
        };
    };
}

test "decompress uncompressed" {
    const allocator = std.testing.allocator;
    const data = "hello world";
    const result = try decompress(allocator, "", data, data.len);
    defer allocator.free(result);
    try std.testing.expectEqualStrings(data, result);
}
