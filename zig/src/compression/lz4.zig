// LZ4 compression/decompression
// FFI bindings to liblz4

const std = @import("std");
const Allocator = std.mem.Allocator;

// LZ4 C API bindings
const c = @cImport({
    @cInclude("lz4.h");
    @cInclude("lz4hc.h");
});

pub const Lz4Error = error{
    CompressionFailed,
    DecompressionFailed,
    OutOfMemory,
    BufferTooSmall,
};

/// Decompress LZ4-compressed data
pub fn decompress(allocator: Allocator, compressed: []const u8, decompressed_size: u64) Lz4Error![]u8 {
    // Allocate output buffer
    const output = allocator.alloc(u8, decompressed_size) catch return error.OutOfMemory;
    errdefer allocator.free(output);

    // Decompress
    const result = c.LZ4_decompress_safe(
        compressed.ptr,
        output.ptr,
        @intCast(compressed.len),
        @intCast(decompressed_size),
    );

    // Check for errors
    if (result < 0) {
        return error.DecompressionFailed;
    }

    // Verify size matches
    if (@as(usize, @intCast(result)) != decompressed_size) {
        return error.DecompressionFailed;
    }

    return output;
}

/// Compress data using LZ4
pub fn compress(allocator: Allocator, data: []const u8, level: i32) Lz4Error![]u8 {
    // Get maximum compressed size
    const max_size = c.LZ4_compressBound(@intCast(data.len));
    if (max_size == 0) {
        return error.CompressionFailed;
    }

    // Allocate buffer
    const output = allocator.alloc(u8, @intCast(max_size)) catch return error.OutOfMemory;
    errdefer allocator.free(output);

    // Use high compression if level > 0
    const result = if (level > 0)
        c.LZ4_compress_HC(
            data.ptr,
            output.ptr,
            @intCast(data.len),
            max_size,
            level,
        )
    else
        c.LZ4_compress_default(
            data.ptr,
            output.ptr,
            @intCast(data.len),
            max_size,
        );

    // Check for errors
    if (result <= 0) {
        return error.CompressionFailed;
    }

    // Resize buffer to actual compressed size
    const final_output = allocator.realloc(output, @intCast(result)) catch {
        // If realloc fails, just return the oversized buffer
        return output[0..@intCast(result)];
    };

    return final_output;
}

test "lz4 roundtrip" {
    const allocator = std.testing.allocator;
    const data = "Hello, MCAP with LZ4 compression!";

    const compressed = try compress(allocator, data, 1);
    defer allocator.free(compressed);

    const decompressed = try decompress(allocator, compressed, data.len);
    defer allocator.free(decompressed);

    try std.testing.expectEqualStrings(data, decompressed);
}
