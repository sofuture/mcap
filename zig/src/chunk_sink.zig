// Chunk buffering and writing logic
// Based on rust/src/chunk_sink.rs
// Buffers messages and records into chunks before writing

const std = @import("std");
const Allocator = std.mem.Allocator;
const records = @import("records.zig");
const compression_module = @import("compression/compression.zig");
const crc32_module = @import("crc32.zig");

pub const ChunkSinkError = error{
    OutOfMemory,
    BufferFull,
    CompressionFailed,
};

/// Manages buffering of messages into chunks
pub const ChunkSink = struct {
    allocator: Allocator,
    buffer: std.ArrayList(u8),
    max_chunk_size: usize,
    compression: compression_module.Compression,
    compression_level: i32,

    message_start_time: ?u64,
    message_end_time: ?u64,

    pub fn init(
        allocator: Allocator,
        max_chunk_size: usize,
        compression: compression_module.Compression,
        compression_level: i32,
    ) ChunkSink {
        return .{
            .allocator = allocator,
            .buffer = .{},
            .max_chunk_size = max_chunk_size,
            .compression = compression,
            .compression_level = compression_level,
            .message_start_time = null,
            .message_end_time = null,
        };
    }

    pub fn deinit(self: *ChunkSink) void {
        self.buffer.deinit(self.allocator);
    }

    /// Add a raw record to the chunk buffer
    pub fn addRecord(self: *ChunkSink, opcode: u8, data: []const u8) !void {
        // Write opcode (1 byte)
        try self.buffer.append(self.allocator, opcode);

        // Write length (8 bytes)
        var len_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &len_bytes, data.len, .little);
        try self.buffer.appendSlice(self.allocator, &len_bytes);

        // Write data
        try self.buffer.appendSlice(self.allocator, data);
    }

    /// Update time range for messages in this chunk
    pub fn updateTimeRange(self: *ChunkSink, log_time: u64) void {
        if (self.message_start_time) |start| {
            if (log_time < start) {
                self.message_start_time = log_time;
            }
        } else {
            self.message_start_time = log_time;
        }

        if (self.message_end_time) |end| {
            if (log_time > end) {
                self.message_end_time = log_time;
            }
        } else {
            self.message_end_time = log_time;
        }
    }

    /// Check if the chunk should be flushed
    pub fn shouldFlush(self: *const ChunkSink) bool {
        return self.buffer.items.len >= self.max_chunk_size;
    }

    /// Get the current uncompressed size
    pub fn size(self: *const ChunkSink) usize {
        return self.buffer.items.len;
    }

    /// Flush the chunk and create a chunk record
    pub fn flush(self: *ChunkSink) !ChunkData {
        if (self.buffer.items.len == 0) {
            return ChunkData{
                .uncompressed_data = &.{},
                .compressed_data = &.{},
                .message_start_time = 0,
                .message_end_time = 0,
                .uncompressed_crc = 0,
            };
        }

        const uncompressed_data = try self.buffer.toOwnedSlice(self.allocator);
        errdefer self.allocator.free(uncompressed_data);

        // Compute CRC of uncompressed data
        const uncompressed_crc = crc32_module.hash(uncompressed_data);

        // Compress the data
        const compressed_data = try compression_module.compress(
            self.allocator,
            self.compression,
            uncompressed_data,
            self.compression_level,
        );
        errdefer self.allocator.free(compressed_data);

        return ChunkData{
            .uncompressed_data = uncompressed_data,
            .compressed_data = compressed_data,
            .message_start_time = self.message_start_time orelse 0,
            .message_end_time = self.message_end_time orelse 0,
            .uncompressed_crc = uncompressed_crc,
        };
    }

    /// Reset the chunk sink for the next chunk
    pub fn reset(self: *ChunkSink) void {
        self.buffer.clearRetainingCapacity();
        self.message_start_time = null;
        self.message_end_time = null;
    }
};

/// Data for a completed chunk
pub const ChunkData = struct {
    uncompressed_data: []u8,
    compressed_data: []u8,
    message_start_time: u64,
    message_end_time: u64,
    uncompressed_crc: u32,
};

test "chunk sink - basic" {
    const allocator = std.testing.allocator;

    var sink = ChunkSink.init(allocator, 1024, .none, 0);
    defer sink.deinit();

    // Add a message record
    const message_data = [_]u8{ 1, 0, 2, 0, 0, 0 }; // Minimal message data
    try sink.addRecord(@intFromEnum(records.Opcode.message), &message_data);
    sink.updateTimeRange(100);

    // Flush and check
    const chunk_data = try sink.flush();
    defer {
        allocator.free(chunk_data.uncompressed_data);
        allocator.free(chunk_data.compressed_data);
    }

    try std.testing.expectEqual(@as(u64, 100), chunk_data.message_start_time);
    try std.testing.expect(chunk_data.uncompressed_data.len > 0);
}
