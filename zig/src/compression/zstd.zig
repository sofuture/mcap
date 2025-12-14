// Zstd compression/decompression
// FFI bindings to libzstd

const std = @import("std");
const Allocator = std.mem.Allocator;

// Zstd C API bindings
const c = @cImport({
    @cInclude("zstd.h");
});

pub const ZstdError = error{
    CompressionFailed,
    DecompressionFailed,
    OutOfMemory,
    BufferTooSmall,
};

/// Decompress zstd-compressed data
pub fn decompress(allocator: Allocator, compressed: []const u8, decompressed_size: u64) ZstdError![]u8 {
    // Allocate output buffer
    const output = allocator.alloc(u8, decompressed_size) catch return error.OutOfMemory;
    errdefer allocator.free(output);

    // Decompress
    const result = c.ZSTD_decompress(
        output.ptr,
        decompressed_size,
        compressed.ptr,
        compressed.len,
    );

    // Check for errors
    if (c.ZSTD_isError(result) != 0) {
        return error.DecompressionFailed;
    }

    // Verify size matches
    if (result != decompressed_size) {
        return error.DecompressionFailed;
    }

    return output;
}

/// Compress data using zstd
pub fn compress(allocator: Allocator, data: []const u8, level: i32) ZstdError![]u8 {
    // Get maximum compressed size
    const max_size = c.ZSTD_compressBound(data.len);

    // Allocate buffer
    const output = allocator.alloc(u8, max_size) catch return error.OutOfMemory;
    errdefer allocator.free(output);

    // Compress
    const result = c.ZSTD_compress(
        output.ptr,
        max_size,
        data.ptr,
        data.len,
        level,
    );

    // Check for errors
    if (c.ZSTD_isError(result) != 0) {
        return error.CompressionFailed;
    }

    // Resize buffer to actual compressed size
    const final_output = allocator.realloc(output, result) catch {
        // If realloc fails, just return the oversized buffer
        return output[0..result];
    };

    return final_output;
}

test "zstd roundtrip" {
    const allocator = std.testing.allocator;
    const data = "Hello, MCAP with zstd compression!";

    const compressed = try compress(allocator, data, 3);
    defer allocator.free(compressed);

    const decompressed = try decompress(allocator, compressed, data.len);
    defer allocator.free(decompressed);

    try std.testing.expectEqualStrings(data, decompressed);
}
