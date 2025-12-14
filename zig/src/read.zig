// High-level read API
// Based on rust/src/read.rs
// Provides MessageStream for iterating over messages with linked channel/schema info

const std = @import("std");
const Allocator = std.mem.Allocator;
const records = @import("records.zig");
const LinearReader = @import("sans_io/linear_reader.zig").LinearReader;
const SummaryReader = @import("sans_io/summary_reader.zig").SummaryReader;

pub const ReadError = error{
    UnknownChannel,
    UnknownSchema,
    InvalidRecord,
    OutOfMemory,
} || records.ParseError || @import("sans_io/linear_reader.zig").LinearReaderError || @import("sans_io/summary_reader.zig").SummaryError;

/// A message with linked channel and schema information
pub const Message = struct {
    channel: Channel,
    schema: ?Schema,
    sequence: u32,
    log_time: u64,
    publish_time: u64,
    data: []const u8,
};

/// Channel information
pub const Channel = struct {
    id: u16,
    schema_id: u16,
    topic: []const u8,
    message_encoding: []const u8,
};

/// Schema information
pub const Schema = struct {
    id: u16,
    name: []const u8,
    encoding: []const u8,
    data: []const u8,
};

/// Summary information extracted from an MCAP file
pub const Summary = struct {
    channels: []ChannelInfo,
    schemas: []SchemaInfo,
    statistics: ?records.OwnedStatistics,

    allocator: Allocator,

    pub fn deinit(self: *Summary) void {
        for (self.channels) |*ch| {
            self.allocator.free(ch.topic);
            self.allocator.free(ch.message_encoding);
        }
        self.allocator.free(self.channels);

        for (self.schemas) |*sch| {
            self.allocator.free(sch.name);
            self.allocator.free(sch.encoding);
        }
        self.allocator.free(self.schemas);

        if (self.statistics) |*stats| {
            stats.deinit(self.allocator);
        }
    }
};

pub const ChannelInfo = struct {
    id: u16,
    schema_id: u16,
    topic: []u8,
    message_encoding: []u8,
};

pub const SchemaInfo = struct {
    id: u16,
    name: []u8,
    encoding: []u8,
};

/// High-level iterator over messages with linked channel and schema information
pub const MessageStream = struct {
    allocator: Allocator,
    linear_reader: LinearReader,
    channels: std.AutoHashMap(u16, records.OwnedChannel),
    schemas: std.AutoHashMap(u16, records.OwnedSchema),
    last_message_data: ?[]u8 = null, // Keep alive until next message

    pub fn init(allocator: Allocator, data: []const u8) !MessageStream {
        return MessageStream{
            .allocator = allocator,
            .linear_reader = LinearReader.init(allocator, data, .{}),
            .channels = std.AutoHashMap(u16, records.OwnedChannel).init(allocator),
            .schemas = std.AutoHashMap(u16, records.OwnedSchema).init(allocator),
        };
    }

    pub fn deinit(self: *MessageStream) void {
        if (self.last_message_data) |data| {
            self.allocator.free(data);
        }

        self.linear_reader.deinit();

        var channel_iter = self.channels.valueIterator();
        while (channel_iter.next()) |ch| {
            var mut_ch = ch.*;
            mut_ch.deinit(self.allocator);
        }
        self.channels.deinit();

        var schema_iter = self.schemas.valueIterator();
        while (schema_iter.next()) |sch| {
            var mut_sch = sch.*;
            mut_sch.deinit(self.allocator);
        }
        self.schemas.deinit();
    }

    pub fn next(self: *MessageStream) ReadError!?Message {
        // Free previous message data
        if (self.last_message_data) |data| {
            self.allocator.free(data);
            self.last_message_data = null;
        }

        while (try self.linear_reader.next()) |raw_record| {
            var record = try records.parseRecord(self.allocator, raw_record.opcode, raw_record.data);
            errdefer record.deinit(self.allocator);

            switch (record) {
                .schema => |sch| {
                    try self.schemas.put(sch.id, sch);
                    // Transfer ownership to hashmap
                    record = .{ .schema = .{
                        .id = 0,
                        .name = &.{},
                        .encoding = &.{},
                        .data = &.{},
                    } };
                },
                .channel => |ch| {
                    try self.channels.put(ch.id, ch);
                    // Transfer ownership to hashmap
                    record = .{ .channel = .{
                        .id = 0,
                        .schema_id = 0,
                        .topic = &.{},
                        .message_encoding = &.{},
                        .metadata = &.{},
                    } };
                },
                .message => |msg| {
                    const channel = self.channels.get(msg.channel_id) orelse {
                        record.deinit(self.allocator);
                        return error.UnknownChannel;
                    };

                    const schema = if (channel.schema_id != 0)
                        self.schemas.get(channel.schema_id)
                    else
                        null;

                    const message = Message{
                        .channel = .{
                            .id = channel.id,
                            .schema_id = channel.schema_id,
                            .topic = channel.topic,
                            .message_encoding = channel.message_encoding,
                        },
                        .schema = if (schema) |sch| Schema{
                            .id = sch.id,
                            .name = sch.name,
                            .encoding = sch.encoding,
                            .data = sch.data,
                        } else null,
                        .sequence = msg.sequence,
                        .log_time = msg.log_time,
                        .publish_time = msg.publish_time,
                        .data = msg.data,
                    };

                    // Keep message data alive
                    self.last_message_data = msg.data;

                    // Transfer ownership, don't free msg.data
                    record = .{ .message = .{
                        .channel_id = 0,
                        .sequence = 0,
                        .log_time = 0,
                        .publish_time = 0,
                        .data = &.{},
                    } };
                    record.deinit(self.allocator);

                    return message;
                },
                else => {
                    record.deinit(self.allocator);
                },
            }
        }

        return null;
    }
};

/// Read summary information from an MCAP file
pub fn readSummary(allocator: Allocator, data: []const u8) !Summary {
    var reader = SummaryReader.init(allocator, data, .{});
    return reader.readSummary();
}

test "message stream - basic" {
    const allocator = std.testing.allocator;

    // Build a minimal MCAP file with a message
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    // Start magic
    try buffer.appendSlice(allocator, &records.MAGIC);

    // Header record
    try buffer.append(allocator, @intFromEnum(records.Opcode.header));
    var len_bytes: [8]u8 = undefined;
    const header_data = [_]u8{
        4, 0, 0, 0, 't', 'e', 's', 't',
        3, 0, 0, 0, 'z', 'i', 'g',
    };
    std.mem.writeInt(u64, &len_bytes, header_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &header_data);

    // Schema record
    try buffer.append(allocator, @intFromEnum(records.Opcode.schema));
    const schema_data = [_]u8{
        1, 0, // id = 1
        4, 0, 0, 0, 't', 'e', 's', 't', // name = "test"
        3, 0, 0, 0, 'r', 'o', 's', // encoding = "ros"
        0, 0, 0, 0, // data length = 0
    };
    std.mem.writeInt(u64, &len_bytes, schema_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &schema_data);

    // Channel record
    try buffer.append(allocator, @intFromEnum(records.Opcode.channel));
    const channel_data = [_]u8{
        1, 0, // id = 1
        1, 0, // schema_id = 1
        6, 0, 0, 0, '/', 't', 'o', 'p', 'i', 'c', // topic = "/topic" (length=6)
        3, 0, 0, 0, 'r', 'o', 's', // message_encoding = "ros" (length=3)
        0, 0, 0, 0, // metadata length = 0
    };
    std.mem.writeInt(u64, &len_bytes, channel_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &channel_data);

    // Message record
    try buffer.append(allocator, @intFromEnum(records.Opcode.message));
    const message_data = [_]u8{
        1, 0, // channel_id = 1
        1, 0, 0, 0, // sequence = 1
        100, 0, 0, 0, 0, 0, 0, 0, // log_time = 100
        101, 0, 0, 0, 0, 0, 0, 0, // publish_time = 101
        'h', 'e', 'l', 'l', 'o', // data = "hello"
    };
    std.mem.writeInt(u64, &len_bytes, message_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &message_data);

    // End magic
    try buffer.appendSlice(allocator, &records.MAGIC);

    // Create message stream
    var stream = try MessageStream.init(allocator, buffer.items);
    defer stream.deinit();

    // Read message
    const msg = (try stream.next()).?;
    try std.testing.expectEqualStrings("/topic", msg.channel.topic);
    try std.testing.expectEqual(@as(u32, 1), msg.sequence);
    try std.testing.expectEqual(@as(u64, 100), msg.log_time);
    try std.testing.expectEqual(@as(u64, 101), msg.publish_time);
    try std.testing.expectEqualStrings("hello", msg.data);

    // Should be done
    try std.testing.expectEqual(@as(?Message, null), try stream.next());
}
