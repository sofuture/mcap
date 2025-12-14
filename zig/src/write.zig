// High-level write API
// Based on rust/src/write.rs
// Provides Writer for creating MCAP files with chunking and compression

const std = @import("std");
const Allocator = std.mem.Allocator;
const records = @import("records.zig");
const ChunkSink = @import("chunk_sink.zig").ChunkSink;
const compression_module = @import("compression/compression.zig");
const crc32_module = @import("crc32.zig");

pub const WriteError = error{
    OutOfMemory,
    WriteError,
    CompressionFailed,
    TooManyChannels,
    TooManySchemas,
};

/// Options for configuring the MCAP writer
pub const WriteOptions = struct {
    /// Profile name (e.g., "ros1", "ros2", etc.)
    profile: []const u8 = "",
    /// Library identifier
    library: []const u8 = "mcap-zig-0.1.0",
    /// Compression algorithm for chunks
    compression: compression_module.Compression = .none,
    /// Compression level (algorithm-specific)
    compression_level: i32 = 3,
    /// Target uncompressed chunk size in bytes
    chunk_size: usize = 768 * 1024, // 768KB default
    /// Use chunking (if false, write messages directly)
    use_chunks: bool = true,
    /// Calculate CRCs
    calculate_crcs: bool = true,
};

/// Main MCAP writer
pub const Writer = struct {
    allocator: Allocator,
    file: std.fs.File,
    options: WriteOptions,

    // State tracking
    channels: std.AutoHashMap(u16, ChannelRecord),
    schemas: std.AutoHashMap(u16, SchemaRecord),
    next_channel_id: u16 = 1,
    next_schema_id: u16 = 1,

    // Chunking state
    chunk_sink: ?ChunkSink = null,
    message_count: u64 = 0,

    // Position tracking for summary
    data_start: u64 = 0,
    data_end: u64 = 0,

    const ChannelRecord = struct {
        id: u16,
        schema_id: u16,
        topic: []u8,
        message_encoding: []u8,
    };

    const SchemaRecord = struct {
        id: u16,
        name: []u8,
        encoding: []u8,
        data: []u8,
    };

    pub fn init(allocator: Allocator, file: std.fs.File, options: WriteOptions) !Writer {
        var writer = Writer{
            .allocator = allocator,
            .file = file,
            .options = options,
            .channels = std.AutoHashMap(u16, ChannelRecord).init(allocator),
            .schemas = std.AutoHashMap(u16, SchemaRecord).init(allocator),
        };

        // Write start magic and header
        try writer.file.writeAll(&records.MAGIC);
        try writer.writeHeader();

        writer.data_start = try writer.file.getPos();

        // Initialize chunk sink if using chunks
        if (options.use_chunks) {
            writer.chunk_sink = ChunkSink.init(
                allocator,
                options.chunk_size,
                options.compression,
                options.compression_level,
            );
        }

        return writer;
    }

    pub fn deinit(self: *Writer) void {
        if (self.chunk_sink) |*sink| {
            sink.deinit();
        }

        var channel_iter = self.channels.valueIterator();
        while (channel_iter.next()) |ch| {
            self.allocator.free(ch.topic);
            self.allocator.free(ch.message_encoding);
        }
        self.channels.deinit();

        var schema_iter = self.schemas.valueIterator();
        while (schema_iter.next()) |sch| {
            self.allocator.free(sch.name);
            self.allocator.free(sch.encoding);
            self.allocator.free(sch.data);
        }
        self.schemas.deinit();
    }

    fn writeHeader(self: *Writer) !void {
        var buffer: std.ArrayList(u8) = .{};
        defer buffer.deinit(self.allocator);

        // Profile
        const profile_len = @as(u32, @intCast(self.options.profile.len));
        var len_bytes: [4]u8 = undefined;
        std.mem.writeInt(u32, &len_bytes, profile_len, .little);
        try buffer.appendSlice(self.allocator, &len_bytes);
        try buffer.appendSlice(self.allocator, self.options.profile);

        // Library
        const library_len = @as(u32, @intCast(self.options.library.len));
        std.mem.writeInt(u32, &len_bytes, library_len, .little);
        try buffer.appendSlice(self.allocator, &len_bytes);
        try buffer.appendSlice(self.allocator, self.options.library);

        try self.writeRecord(@intFromEnum(records.Opcode.header), buffer.items);
    }

    fn writeRecord(self: *Writer, opcode: u8, data: []const u8) !void {
        // Write opcode (1 byte) + length (8 bytes) + data
        try self.file.writeAll(&[_]u8{opcode});
        var len_bytes: [8]u8 = undefined;
        std.mem.writeInt(u64, &len_bytes, data.len, .little);
        try self.file.writeAll(&len_bytes);
        try self.file.writeAll(data);
    }

    /// Register a new schema and return its ID
    pub fn addSchema(self: *Writer, name: []const u8, encoding: []const u8, data: []const u8) !u16 {
        if (self.next_schema_id == 0) return error.TooManySchemas;

        const id = self.next_schema_id;
        self.next_schema_id += 1;

        // Write schema record
        var buffer: std.ArrayList(u8) = .{};
        defer buffer.deinit(self.allocator);

        var temp: [4]u8 = undefined;
        std.mem.writeInt(u16, temp[0..2], id, .little);
        try buffer.appendSlice(self.allocator, temp[0..2]);
        std.mem.writeInt(u32, &temp, @intCast(name.len), .little);
        try buffer.appendSlice(self.allocator, &temp);
        try buffer.appendSlice(self.allocator, name);
        std.mem.writeInt(u32, &temp, @intCast(encoding.len), .little);
        try buffer.appendSlice(self.allocator, &temp);
        try buffer.appendSlice(self.allocator, encoding);
        std.mem.writeInt(u32, &temp, @intCast(data.len), .little);
        try buffer.appendSlice(self.allocator, &temp);
        try buffer.appendSlice(self.allocator, data);

        try self.writeRecord(@intFromEnum(records.Opcode.schema), buffer.items);

        // Store in map
        try self.schemas.put(id, .{
            .id = id,
            .name = try self.allocator.dupe(u8, name),
            .encoding = try self.allocator.dupe(u8, encoding),
            .data = try self.allocator.dupe(u8, data),
        });

        return id;
    }

    /// Register a new channel and return its ID
    pub fn addChannel(
        self: *Writer,
        schema_id: u16,
        topic: []const u8,
        message_encoding: []const u8,
    ) !u16 {
        if (self.next_channel_id == 0) return error.TooManyChannels;

        const id = self.next_channel_id;
        self.next_channel_id += 1;

        // Write channel record
        var buffer: std.ArrayList(u8) = .{};
        defer buffer.deinit(self.allocator);

        var temp: [4]u8 = undefined;
        std.mem.writeInt(u16, temp[0..2], id, .little);
        try buffer.appendSlice(self.allocator, temp[0..2]);
        std.mem.writeInt(u16, temp[0..2], schema_id, .little);
        try buffer.appendSlice(self.allocator, temp[0..2]);
        std.mem.writeInt(u32, &temp, @intCast(topic.len), .little);
        try buffer.appendSlice(self.allocator, &temp);
        try buffer.appendSlice(self.allocator, topic);
        std.mem.writeInt(u32, &temp, @intCast(message_encoding.len), .little);
        try buffer.appendSlice(self.allocator, &temp);
        try buffer.appendSlice(self.allocator, message_encoding);
        std.mem.writeInt(u32, &temp, 0, .little);
        try buffer.appendSlice(self.allocator, &temp);

        if (self.chunk_sink) |*sink| {
            // Add to chunk
            try sink.addRecord(@intFromEnum(records.Opcode.channel), buffer.items);
        } else {
            // Write directly
            try self.writeRecord(@intFromEnum(records.Opcode.channel), buffer.items);
        }

        // Store in map
        try self.channels.put(id, .{
            .id = id,
            .schema_id = schema_id,
            .topic = try self.allocator.dupe(u8, topic),
            .message_encoding = try self.allocator.dupe(u8, message_encoding),
        });

        return id;
    }

    /// Write a message
    pub fn writeMessage(
        self: *Writer,
        channel_id: u16,
        sequence: u32,
        log_time: u64,
        publish_time: u64,
        data: []const u8,
    ) !void {
        var buffer: std.ArrayList(u8) = .{};
        defer buffer.deinit(self.allocator);

        var temp: [8]u8 = undefined;
        std.mem.writeInt(u16, temp[0..2], channel_id, .little);
        try buffer.appendSlice(self.allocator, temp[0..2]);
        std.mem.writeInt(u32, temp[0..4], sequence, .little);
        try buffer.appendSlice(self.allocator, temp[0..4]);
        std.mem.writeInt(u64, &temp, log_time, .little);
        try buffer.appendSlice(self.allocator, &temp);
        std.mem.writeInt(u64, &temp, publish_time, .little);
        try buffer.appendSlice(self.allocator, &temp);
        try buffer.appendSlice(self.allocator, data);

        if (self.chunk_sink) |*sink| {
            // Add to chunk
            try sink.addRecord(@intFromEnum(records.Opcode.message), buffer.items);
            sink.updateTimeRange(log_time);

            // Flush chunk if needed
            if (sink.shouldFlush()) {
                try self.flushChunk();
            }
        } else {
            // Write directly
            try self.writeRecord(@intFromEnum(records.Opcode.message), buffer.items);
        }

        self.message_count += 1;
    }

    fn flushChunk(self: *Writer) !void {
        var sink = &(self.chunk_sink orelse return);

        const chunk_data = try sink.flush();
        defer {
            self.allocator.free(chunk_data.uncompressed_data);
            self.allocator.free(chunk_data.compressed_data);
        }

        if (chunk_data.compressed_data.len == 0) return;

        // Write chunk record
        var buffer: std.ArrayList(u8) = .{};
        defer buffer.deinit(self.allocator);

        var temp: [8]u8 = undefined;
        std.mem.writeInt(u64, &temp, chunk_data.message_start_time, .little);
        try buffer.appendSlice(self.allocator, &temp);
        std.mem.writeInt(u64, &temp, chunk_data.message_end_time, .little);
        try buffer.appendSlice(self.allocator, &temp);
        std.mem.writeInt(u64, &temp, chunk_data.uncompressed_data.len, .little);
        try buffer.appendSlice(self.allocator, &temp);
        std.mem.writeInt(u32, temp[0..4], chunk_data.uncompressed_crc, .little);
        try buffer.appendSlice(self.allocator, temp[0..4]);

        const compression_str = self.options.compression.toString();
        std.mem.writeInt(u32, temp[0..4], @intCast(compression_str.len), .little);
        try buffer.appendSlice(self.allocator, temp[0..4]);
        try buffer.appendSlice(self.allocator, compression_str);

        std.mem.writeInt(u64, &temp, chunk_data.compressed_data.len, .little);
        try buffer.appendSlice(self.allocator, &temp);
        try buffer.appendSlice(self.allocator, chunk_data.compressed_data);

        try self.writeRecord(@intFromEnum(records.Opcode.chunk), buffer.items);

        // Reset sink for next chunk
        sink.reset();
    }

    /// Finish writing and close the file
    pub fn finish(self: *Writer) !void {
        // Flush any remaining chunk
        if (self.chunk_sink != null) {
            try self.flushChunk();
        }

        self.data_end = try self.file.getPos();

        // Write footer
        var buffer: std.ArrayList(u8) = .{};
        defer buffer.deinit(self.allocator);

        var temp: [8]u8 = undefined;
        std.mem.writeInt(u64, &temp, 0, .little);
        try buffer.appendSlice(self.allocator, &temp);
        std.mem.writeInt(u64, &temp, 0, .little);
        try buffer.appendSlice(self.allocator, &temp);
        std.mem.writeInt(u32, temp[0..4], 0, .little);
        try buffer.appendSlice(self.allocator, temp[0..4]);

        try self.writeRecord(@intFromEnum(records.Opcode.footer), buffer.items);

        // Write end magic
        try self.file.writeAll(&records.MAGIC);
    }
};

test "writer - basic" {
    const allocator = std.testing.allocator;

    // Create temporary file
    var tmpdir = std.testing.tmpDir(.{});
    defer tmpdir.cleanup();
    var dir = tmpdir.dir;

    const file = try dir.createFile("test.mcap", .{ .read = true });
    defer file.close();

    // Create writer
    var writer = try Writer.init(allocator, file, .{
        .use_chunks = false, // Simpler for testing
    });
    defer writer.deinit();

    // Add schema and channel
    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Write message
    try writer.writeMessage(channel_id, 1, 100, 101, "hello");

    // Finish
    try writer.finish();

    // Verify file was created
    const stat = try file.stat();
    try std.testing.expect(stat.size > 0);
}
