// Unit tests for read APIs

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");

test "linear reader - read simple file" {
    const allocator = testing.allocator;

    // Build minimal MCAP file
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    // Start magic
    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Header
    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.header));
    var len_bytes: [8]u8 = undefined;
    const header_data = [_]u8{
        4, 0, 0, 0, 't', 'e', 's', 't',
        3, 0, 0, 0, 'z', 'i', 'g',
    };
    std.mem.writeInt(u64, &len_bytes, header_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &header_data);

    // End magic
    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Create reader
    var reader = mcap.LinearReader.init(allocator, buffer.items, .{});
    defer reader.deinit();

    // Read header
    const record = (try reader.next()) orelse return error.NoRecord;
    try testing.expectEqual(@intFromEnum(mcap.records.Opcode.header), record.opcode);

    // Should be done
    try testing.expectEqual(@as(?@TypeOf(record), null), try reader.next());
}

test "message stream - read messages" {
    const allocator = testing.allocator;

    // Build MCAP with message
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Header
    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.header));
    var len_bytes: [8]u8 = undefined;
    const header_data = [_]u8{ 0, 0, 0, 0, 0, 0, 0, 0 };
    std.mem.writeInt(u64, &len_bytes, header_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &header_data);

    // Channel
    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.channel));
    const channel_data = [_]u8{
        1, 0, // id
        0,   0, // schema_id
        6,   0,
        0,   0,
        '/', 't',
        'o', 'p',
        'i', 'c',
        0, 0, 0, 0, // encoding
        0, 0, 0, 0, // metadata
    };
    std.mem.writeInt(u64, &len_bytes, channel_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &channel_data);

    // Message
    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.message));
    const msg_data = [_]u8{
        1, 0, // channel_id
        1, 0, 0, 0, // sequence
        100, 0, 0, 0, 0, 0, 0, 0, // log_time
        100, 0,   0, 0, 0, 0, 0, 0, // publish_time
        'h', 'i',
    };
    std.mem.writeInt(u64, &len_bytes, msg_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &msg_data);

    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Read with MessageStream
    var stream = try mcap.MessageStream.init(allocator, buffer.items);
    defer stream.deinit();

    const msg = (try stream.next()) orelse return error.NoMessage;
    try testing.expectEqual(@as(u16, 1), msg.channel.id);
    try testing.expectEqualStrings("/topic", msg.channel.topic);
    try testing.expectEqualStrings("hi", msg.data);
}
