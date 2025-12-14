// Compression interface and dispatch
// Based on rust/src/sans_io/zstd.rs and lz4.rs

const std = @import("std");
const build_options = @import("build_options");
const Allocator = std.mem.Allocator;

const zstd = @import("zstd.zig");
const lz4 = @import("lz4.zig");

pub const CompressionError = error{
    UnsupportedCompression,
    CompressionFailed,
    DecompressionFailed,
    OutOfMemory,
    BufferTooSmall,
};

pub const Compression = enum {
    none,
    zstd,
    lz4,

    pub fn fromString(s: []const u8) !Compression {
        if (std.mem.eql(u8, s, "")) return .none;
        if (std.mem.eql(u8, s, "zstd")) return .zstd;
        if (std.mem.eql(u8, s, "lz4")) return .lz4;
        return error.UnknownCompression;
    }

    pub fn toString(self: Compression) []const u8 {
        return switch (self) {
            .none => "",
            .zstd => "zstd",
            .lz4 => "lz4",
        };
    }
};

/// Decompress data using the specified compression algorithm
pub fn decompress(
    allocator: Allocator,
    compression: Compression,
    data: []const u8,
    decompressed_size: u64,
) CompressionError![]u8 {
    return switch (compression) {
        .none => allocator.dupe(u8, data) catch return error.OutOfMemory,
        .zstd => blk: {
            if (build_options.zstd_enabled) {
                break :blk zstd.decompress(allocator, data, decompressed_size) catch |err| {
                    return switch (err) {
                        error.OutOfMemory => error.OutOfMemory,
                        error.DecompressionFailed => error.DecompressionFailed,
                        else => error.DecompressionFailed,
                    };
                };
            } else {
                return error.UnsupportedCompression;
            }
        },
        .lz4 => blk: {
            if (build_options.lz4_enabled) {
                break :blk lz4.decompress(allocator, data, decompressed_size) catch |err| {
                    return switch (err) {
                        error.OutOfMemory => error.OutOfMemory,
                        error.DecompressionFailed => error.DecompressionFailed,
                        else => error.DecompressionFailed,
                    };
                };
            } else {
                return error.UnsupportedCompression;
            }
        },
    };
}

/// Compress data using the specified compression algorithm
pub fn compress(
    allocator: Allocator,
    compression: Compression,
    data: []const u8,
    level: i32,
) CompressionError![]u8 {
    return switch (compression) {
        .none => allocator.dupe(u8, data) catch return error.OutOfMemory,
        .zstd => blk: {
            if (build_options.zstd_enabled) {
                break :blk zstd.compress(allocator, data, level) catch |err| {
                    return switch (err) {
                        error.OutOfMemory => error.OutOfMemory,
                        error.CompressionFailed => error.CompressionFailed,
                        else => error.CompressionFailed,
                    };
                };
            } else {
                return error.UnsupportedCompression;
            }
        },
        .lz4 => blk: {
            if (build_options.lz4_enabled) {
                break :blk lz4.compress(allocator, data, level) catch |err| {
                    return switch (err) {
                        error.OutOfMemory => error.OutOfMemory,
                        error.CompressionFailed => error.CompressionFailed,
                        else => error.CompressionFailed,
                    };
                };
            } else {
                return error.UnsupportedCompression;
            }
        },
    };
}

test "compression enum" {
    try std.testing.expectEqual(Compression.none, try Compression.fromString(""));
    try std.testing.expectEqual(Compression.zstd, try Compression.fromString("zstd"));
    try std.testing.expectEqual(Compression.lz4, try Compression.fromString("lz4"));

    try std.testing.expectEqualStrings("", Compression.none.toString());
    try std.testing.expectEqualStrings("zstd", Compression.zstd.toString());
    try std.testing.expectEqualStrings("lz4", Compression.lz4.toString());
}

test "compress and decompress none" {
    const allocator = std.testing.allocator;
    const data = "Hello, MCAP!";

    const compressed = try compress(allocator, .none, data, 0);
    defer allocator.free(compressed);

    const decompressed = try decompress(allocator, .none, compressed, data.len);
    defer allocator.free(decompressed);

    try std.testing.expectEqualStrings(data, decompressed);
}
