// MCAP record types and parsing
// Based on rust/src/records.rs
// Spec: https://github.com/foxglove/mcap/tree/main/docs/specification

const std = @import("std");
const Allocator = std.mem.Allocator;

/// MCAP opcodes identifying record types
pub const Opcode = enum(u8) {
    header = 0x01,
    footer = 0x02,
    schema = 0x03,
    channel = 0x04,
    message = 0x05,
    chunk = 0x06,
    message_index = 0x07,
    chunk_index = 0x08,
    attachment = 0x09,
    attachment_index = 0x0A,
    statistics = 0x0B,
    metadata = 0x0C,
    metadata_index = 0x0D,
    summary_offset = 0x0E,
    data_end = 0x0F,

    _,
};

/// MCAP magic bytes at start and end of file
pub const MAGIC: [8]u8 = [_]u8{ 0x89, 'M', 'C', 'A', 'P', 0x30, '\r', '\n' };

/// Errors that can occur during record parsing
pub const ParseError = error{
    BadMagic,
    UnexpectedEof,
    InvalidRecord,
    RecordTooShort,
    InvalidUtf8,
    OutOfMemory,
    Overflow,
};

/// Parse result type
pub fn ParseResult(comptime T: type) type {
    return ParseError!T;
}

/// A parsed record with data owned by the parser
pub const OwnedRecord = union(Opcode) {
    header: OwnedHeader,
    footer: Footer,
    schema: OwnedSchema,
    channel: OwnedChannel,
    message: OwnedMessage,
    chunk: OwnedChunk,
    message_index: OwnedMessageIndex,
    chunk_index: OwnedChunkIndex,
    attachment: OwnedAttachment,
    attachment_index: OwnedAttachmentIndex,
    statistics: OwnedStatistics,
    metadata: OwnedMetadata,
    metadata_index: OwnedMetadataIndex,
    summary_offset: SummaryOffset,
    data_end: DataEnd,

    pub fn deinit(self: *OwnedRecord, allocator: Allocator) void {
        switch (self.*) {
            .header => |*h| h.deinit(allocator),
            .footer => {},
            .schema => |*s| s.deinit(allocator),
            .channel => |*c| c.deinit(allocator),
            .message => |*m| m.deinit(allocator),
            .chunk => |*ch| ch.deinit(allocator),
            .message_index => |*mi| mi.deinit(allocator),
            .chunk_index => |*ci| ci.deinit(allocator),
            .attachment => |*a| a.deinit(allocator),
            .attachment_index => |*ai| ai.deinit(allocator),
            .statistics => |*s| s.deinit(allocator),
            .metadata => |*m| m.deinit(allocator),
            .metadata_index => |*mi| mi.deinit(allocator),
            .summary_offset => {},
            .data_end => {},
        }
    }
};

/// Header record (opcode 0x01)
pub const OwnedHeader = struct {
    profile: []u8,
    library: []u8,

    pub fn deinit(self: *OwnedHeader, allocator: Allocator) void {
        allocator.free(self.profile);
        allocator.free(self.library);
    }
};

/// Footer record (opcode 0x02)
pub const Footer = struct {
    summary_start: u64,
    summary_offset_start: u64,
    summary_crc: u32,
};

/// Schema record (opcode 0x03)
pub const OwnedSchema = struct {
    id: u16,
    name: []u8,
    encoding: []u8,
    data: []u8,

    pub fn deinit(self: *OwnedSchema, allocator: Allocator) void {
        allocator.free(self.name);
        allocator.free(self.encoding);
        allocator.free(self.data);
    }
};

/// Key-value pair
pub const KeyValue = struct {
    key: []u8,
    value: []u8,
};

/// Channel record (opcode 0x04)
pub const OwnedChannel = struct {
    id: u16,
    schema_id: u16,
    topic: []u8,
    message_encoding: []u8,
    metadata: []KeyValue,

    pub fn deinit(self: *OwnedChannel, allocator: Allocator) void {
        allocator.free(self.topic);
        allocator.free(self.message_encoding);
        for (self.metadata) |kv| {
            allocator.free(kv.key);
            allocator.free(kv.value);
        }
        allocator.free(self.metadata);
    }
};

/// Message record (opcode 0x05)
pub const OwnedMessage = struct {
    channel_id: u16,
    sequence: u32,
    log_time: u64,
    publish_time: u64,
    data: []u8,

    pub fn deinit(self: *OwnedMessage, allocator: Allocator) void {
        allocator.free(self.data);
    }
};

/// Chunk record (opcode 0x06)
pub const OwnedChunk = struct {
    message_start_time: u64,
    message_end_time: u64,
    uncompressed_size: u64,
    uncompressed_crc: u32,
    compression: []u8,
    compressed_data: []u8,

    pub fn deinit(self: *OwnedChunk, allocator: Allocator) void {
        allocator.free(self.compression);
        allocator.free(self.compressed_data);
    }
};

/// Message index entry
pub const MessageIndexEntry = struct {
    log_time: u64,
    offset: u64,
};

/// Message index record (opcode 0x07)
pub const OwnedMessageIndex = struct {
    channel_id: u16,
    records: []MessageIndexEntry,

    pub fn deinit(self: *OwnedMessageIndex, allocator: Allocator) void {
        allocator.free(self.records);
    }
};

/// Message index offset entry
pub const MessageIndexOffset = struct {
    channel_id: u16,
    offset: u64,
};

/// Chunk index record (opcode 0x08)
pub const OwnedChunkIndex = struct {
    message_start_time: u64,
    message_end_time: u64,
    chunk_start_offset: u64,
    chunk_length: u64,
    message_index_offsets: []MessageIndexOffset,
    message_index_length: u64,
    compression: []u8,
    compressed_size: u64,
    uncompressed_size: u64,

    pub fn deinit(self: *OwnedChunkIndex, allocator: Allocator) void {
        allocator.free(self.message_index_offsets);
        allocator.free(self.compression);
    }
};

/// Attachment record (opcode 0x09)
pub const OwnedAttachment = struct {
    log_time: u64,
    create_time: u64,
    name: []u8,
    media_type: []u8,
    data: []u8,
    crc: u32,

    pub fn deinit(self: *OwnedAttachment, allocator: Allocator) void {
        allocator.free(self.name);
        allocator.free(self.media_type);
        allocator.free(self.data);
    }
};

/// Attachment index record (opcode 0x0A)
pub const OwnedAttachmentIndex = struct {
    offset: u64,
    length: u64,
    log_time: u64,
    create_time: u64,
    data_size: u64,
    name: []u8,
    media_type: []u8,

    pub fn deinit(self: *OwnedAttachmentIndex, allocator: Allocator) void {
        allocator.free(self.name);
        allocator.free(self.media_type);
    }
};

/// Channel message count entry
pub const ChannelMessageCount = struct {
    channel_id: u16,
    message_count: u64,
};

/// Statistics record (opcode 0x0B)
pub const OwnedStatistics = struct {
    message_count: u64,
    schema_count: u16,
    channel_count: u32,
    attachment_count: u32,
    metadata_count: u32,
    chunk_count: u32,
    message_start_time: u64,
    message_end_time: u64,
    channel_message_counts: []ChannelMessageCount,

    pub fn deinit(self: *OwnedStatistics, allocator: Allocator) void {
        allocator.free(self.channel_message_counts);
    }
};

/// Metadata record (opcode 0x0C)
pub const OwnedMetadata = struct {
    name: []u8,
    metadata: []KeyValue,

    pub fn deinit(self: *OwnedMetadata, allocator: Allocator) void {
        allocator.free(self.name);
        for (self.metadata) |kv| {
            allocator.free(kv.key);
            allocator.free(kv.value);
        }
        allocator.free(self.metadata);
    }
};

/// Metadata index record (opcode 0x0D)
pub const OwnedMetadataIndex = struct {
    offset: u64,
    length: u64,
    name: []u8,

    pub fn deinit(self: *OwnedMetadataIndex, allocator: Allocator) void {
        allocator.free(self.name);
    }
};

/// Summary offset record (opcode 0x0E)
pub const SummaryOffset = struct {
    group_opcode: Opcode,
    group_start: u64,
    group_length: u64,
};

/// Data end record (opcode 0x0F)
pub const DataEnd = struct {
    data_section_crc: u32,
};

/// Helper for reading from a byte slice with bounds checking
const Reader = struct {
    data: []const u8,
    pos: usize = 0,

    fn init(data: []const u8) Reader {
        return .{ .data = data };
    }

    fn readInt(self: *Reader, comptime T: type) ParseError!T {
        const size = @sizeOf(T);
        if (self.pos + size > self.data.len) return error.UnexpectedEof;
        const value = std.mem.readInt(T, self.data[self.pos..][0..size], .little);
        self.pos += size;
        return value;
    }

    fn readBytes(self: *Reader, len: usize) ParseError![]const u8 {
        if (self.pos + len > self.data.len) return error.UnexpectedEof;
        const slice = self.data[self.pos .. self.pos + len];
        self.pos += len;
        return slice;
    }

    fn readString(self: *Reader, allocator: Allocator) ParseError![]u8 {
        const len = try self.readInt(u32);
        if (self.pos + len > self.data.len) return error.UnexpectedEof;
        const str = try allocator.alloc(u8, len);
        @memcpy(str, self.data[self.pos .. self.pos + len]);
        self.pos += len;
        return str;
    }

    fn remaining(self: *const Reader) usize {
        return self.data.len - self.pos;
    }
};

/// Parse a string map (used for metadata)
fn parseStringMap(allocator: Allocator, reader: *Reader) ParseError![]KeyValue {
    const byte_len = try reader.readInt(u32);
    const start_pos = reader.pos;
    var kvs: std.ArrayList(KeyValue) = .{};
    errdefer {
        for (kvs.items) |kv| {
            allocator.free(kv.key);
            allocator.free(kv.value);
        }
        kvs.deinit(allocator);
    }

    while (reader.pos - start_pos < byte_len) {
        const key = try reader.readString(allocator);
        errdefer allocator.free(key);
        const value = try reader.readString(allocator);
        errdefer allocator.free(value);
        try kvs.append(allocator, .{ .key = key, .value = value });
    }

    return kvs.toOwnedSlice(allocator);
}

/// Parse an array of values (used for message index entries, etc.)
fn parseArray(allocator: Allocator, reader: *Reader, comptime T: type) ParseError![]T {
    const byte_len = try reader.readInt(u32);
    const entry_size = @sizeOf(T);
    const count = byte_len / entry_size;

    const items = try allocator.alloc(T, count);
    errdefer allocator.free(items);

    for (items) |*item| {
        item.* = switch (T) {
            MessageIndexEntry => .{
                .log_time = try reader.readInt(u64),
                .offset = try reader.readInt(u64),
            },
            MessageIndexOffset => .{
                .channel_id = try reader.readInt(u16),
                .offset = try reader.readInt(u64),
            },
            ChannelMessageCount => .{
                .channel_id = try reader.readInt(u16),
                .message_count = try reader.readInt(u64),
            },
            else => @compileError("Unsupported type for parseArray"),
        };
    }

    return items;
}

/// Parse a record from opcode and data bytes
pub fn parseRecord(allocator: Allocator, opcode: u8, data: []const u8) ParseError!OwnedRecord {
    var reader = Reader.init(data);

    return switch (@as(Opcode, @enumFromInt(opcode))) {
        .header => .{
            .header = .{
                .profile = try reader.readString(allocator),
                .library = try reader.readString(allocator),
            },
        },
        .footer => .{
            .footer = .{
                .summary_start = try reader.readInt(u64),
                .summary_offset_start = try reader.readInt(u64),
                .summary_crc = try reader.readInt(u32),
            },
        },
        .schema => blk: {
            const id = try reader.readInt(u16);
            const name = try reader.readString(allocator);
            errdefer allocator.free(name);
            const encoding = try reader.readString(allocator);
            errdefer allocator.free(encoding);
            const data_len = try reader.readInt(u32);
            const schema_data = try allocator.alloc(u8, data_len);
            errdefer allocator.free(schema_data);
            const bytes = try reader.readBytes(data_len);
            @memcpy(schema_data, bytes);
            break :blk .{ .schema = .{
                .id = id,
                .name = name,
                .encoding = encoding,
                .data = schema_data,
            } };
        },
        .channel => blk: {
            const id = try reader.readInt(u16);
            const schema_id = try reader.readInt(u16);
            const topic = try reader.readString(allocator);
            errdefer allocator.free(topic);
            const message_encoding = try reader.readString(allocator);
            errdefer allocator.free(message_encoding);
            const metadata = try parseStringMap(allocator, &reader);
            break :blk .{ .channel = .{
                .id = id,
                .schema_id = schema_id,
                .topic = topic,
                .message_encoding = message_encoding,
                .metadata = metadata,
            } };
        },
        .message => blk: {
            const channel_id = try reader.readInt(u16);
            const sequence = try reader.readInt(u32);
            const log_time = try reader.readInt(u64);
            const publish_time = try reader.readInt(u64);
            const remaining_data = try allocator.dupe(u8, data[reader.pos..]);
            break :blk .{ .message = .{
                .channel_id = channel_id,
                .sequence = sequence,
                .log_time = log_time,
                .publish_time = publish_time,
                .data = remaining_data,
            } };
        },
        .chunk => blk: {
            const message_start_time = try reader.readInt(u64);
            const message_end_time = try reader.readInt(u64);
            const uncompressed_size = try reader.readInt(u64);
            const uncompressed_crc = try reader.readInt(u32);
            const compression = try reader.readString(allocator);
            errdefer allocator.free(compression);
            _ = try reader.readInt(u64); // compressed_size
            const compressed_data = try allocator.dupe(u8, data[reader.pos..]);
            break :blk .{ .chunk = .{
                .message_start_time = message_start_time,
                .message_end_time = message_end_time,
                .uncompressed_size = uncompressed_size,
                .uncompressed_crc = uncompressed_crc,
                .compression = compression,
                .compressed_data = compressed_data,
            } };
        },
        .message_index => blk: {
            const channel_id = try reader.readInt(u16);
            const records = try parseArray(allocator, &reader, MessageIndexEntry);
            break :blk .{ .message_index = .{
                .channel_id = channel_id,
                .records = records,
            } };
        },
        .chunk_index => blk: {
            const message_start_time = try reader.readInt(u64);
            const message_end_time = try reader.readInt(u64);
            const chunk_start_offset = try reader.readInt(u64);
            const chunk_length = try reader.readInt(u64);
            const message_index_offsets = try parseArray(allocator, &reader, MessageIndexOffset);
            errdefer allocator.free(message_index_offsets);
            const message_index_length = try reader.readInt(u64);
            const compression = try reader.readString(allocator);
            errdefer allocator.free(compression);
            _ = try reader.readInt(u64); // compressed_size
            const uncompressed_size = try reader.readInt(u64);
            break :blk .{
                .chunk_index = .{
                    .message_start_time = message_start_time,
                    .message_end_time = message_end_time,
                    .chunk_start_offset = chunk_start_offset,
                    .chunk_length = chunk_length,
                    .message_index_offsets = message_index_offsets,
                    .message_index_length = message_index_length,
                    .compression = compression,
                    .compressed_size = 0,
                    .uncompressed_size = uncompressed_size,
                },
            };
        },
        .attachment => blk: {
            const log_time = try reader.readInt(u64);
            const create_time = try reader.readInt(u64);
            const name = try reader.readString(allocator);
            errdefer allocator.free(name);
            const media_type = try reader.readString(allocator);
            errdefer allocator.free(media_type);
            const data_len = try reader.readInt(u64);
            const attachment_data = try allocator.alloc(u8, data_len);
            errdefer allocator.free(attachment_data);
            const bytes = try reader.readBytes(data_len);
            @memcpy(attachment_data, bytes);
            const crc = try reader.readInt(u32);
            break :blk .{ .attachment = .{
                .log_time = log_time,
                .create_time = create_time,
                .name = name,
                .media_type = media_type,
                .data = attachment_data,
                .crc = crc,
            } };
        },
        .attachment_index => blk: {
            const offset = try reader.readInt(u64);
            const length = try reader.readInt(u64);
            const log_time = try reader.readInt(u64);
            const create_time = try reader.readInt(u64);
            const data_size = try reader.readInt(u64);
            const name = try reader.readString(allocator);
            errdefer allocator.free(name);
            const media_type = try reader.readString(allocator);
            break :blk .{ .attachment_index = .{
                .offset = offset,
                .length = length,
                .log_time = log_time,
                .create_time = create_time,
                .data_size = data_size,
                .name = name,
                .media_type = media_type,
            } };
        },
        .statistics => blk: {
            const message_count = try reader.readInt(u64);
            const schema_count = try reader.readInt(u16);
            const channel_count = try reader.readInt(u32);
            const attachment_count = try reader.readInt(u32);
            const metadata_count = try reader.readInt(u32);
            const chunk_count = try reader.readInt(u32);
            const message_start_time = try reader.readInt(u64);
            const message_end_time = try reader.readInt(u64);
            const channel_message_counts = try parseArray(allocator, &reader, ChannelMessageCount);
            break :blk .{ .statistics = .{
                .message_count = message_count,
                .schema_count = schema_count,
                .channel_count = channel_count,
                .attachment_count = attachment_count,
                .metadata_count = metadata_count,
                .chunk_count = chunk_count,
                .message_start_time = message_start_time,
                .message_end_time = message_end_time,
                .channel_message_counts = channel_message_counts,
            } };
        },
        .metadata => blk: {
            const name = try reader.readString(allocator);
            errdefer allocator.free(name);
            const metadata = try parseStringMap(allocator, &reader);
            break :blk .{ .metadata = .{
                .name = name,
                .metadata = metadata,
            } };
        },
        .metadata_index => blk: {
            const offset = try reader.readInt(u64);
            const length = try reader.readInt(u64);
            const name = try reader.readString(allocator);
            break :blk .{ .metadata_index = .{
                .offset = offset,
                .length = length,
                .name = name,
            } };
        },
        .summary_offset => .{
            .summary_offset = .{
                .group_opcode = @enumFromInt(try reader.readInt(u8)),
                .group_start = try reader.readInt(u64),
                .group_length = try reader.readInt(u64),
            },
        },
        .data_end => .{
            .data_end = .{
                .data_section_crc = try reader.readInt(u32),
            },
        },
        _ => error.InvalidRecord,
    };
}

test "magic bytes" {
    try std.testing.expectEqualSlices(u8, &MAGIC, "\x89MCAP0\r\n");
}

test "parse header record" {
    const allocator = std.testing.allocator;

    // Profile length (4) + "test" + Library length (4) + "lib1"
    const data = [_]u8{
        4, 0, 0, 0, 't', 'e', 's', 't',
        4, 0, 0, 0, 'l', 'i', 'b', '1',
    };

    var record = try parseRecord(allocator, @intFromEnum(Opcode.header), &data);
    defer record.deinit(allocator);

    try std.testing.expectEqualStrings("test", record.header.profile);
    try std.testing.expectEqualStrings("lib1", record.header.library);
}

test "parse footer record" {
    const allocator = std.testing.allocator;

    var data = [_]u8{0} ** 20;
    std.mem.writeInt(u64, data[0..8], 100, .little);
    std.mem.writeInt(u64, data[8..16], 200, .little);
    std.mem.writeInt(u32, data[16..20], 0x12345678, .little);

    var record = try parseRecord(allocator, @intFromEnum(Opcode.footer), &data);
    defer record.deinit(allocator);

    try std.testing.expectEqual(@as(u64, 100), record.footer.summary_start);
    try std.testing.expectEqual(@as(u64, 200), record.footer.summary_offset_start);
    try std.testing.expectEqual(@as(u32, 0x12345678), record.footer.summary_crc);
}
