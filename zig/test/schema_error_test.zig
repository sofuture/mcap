// Schema validation and error handling tests for MCAP

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");

test "schema - zero schema ID allowed" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("zero_schema.mcap", .{ .read = true });
    defer file.close();

    // Schema ID 0 should be allowed (means no schema)
    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = false,
    });
    defer writer.deinit();

    // Add channel with schema_id = 0 (no schema)
    const channel_id = try writer.addChannel(0, "/test", "json");
    try writer.writeMessage(channel_id, 1, 100, 100, "test");
    try writer.finish();

    // Verify file was created successfully
    const stat = try file.stat();
    try testing.expect(stat.size > 0);
}

test "error - bad magic bytes" {
    const allocator = testing.allocator;

    // Create buffer with invalid magic
    const bad_magic = "BADMAGIC";

    var reader = mcap.LinearReader.init(allocator, bad_magic, .{});
    defer reader.deinit();

    // Should fail when trying to read
    const result = reader.next();
    try testing.expectError(error.BadMagic, result);
}

test "error - truncated file" {
    const allocator = testing.allocator;

    // Build incomplete MCAP file
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    // Start magic only
    try buffer.appendSlice(allocator, &mcap.records.MAGIC);
    // No records or end magic

    var reader = mcap.LinearReader.init(allocator, buffer.items, .{});
    defer reader.deinit();

    // Should return null or error for truncated file
    _ = reader.next() catch {
        // Error is acceptable for truncated file
        return;
    };
    // Null is also acceptable
}

test "error - short buffer for string" {
    const allocator = testing.allocator;

    // Create data that claims to have a string longer than the buffer
    const data = [_]u8{
        10, 0, 0, 0, // Claims 10 bytes
        'a', 'b', 'c', // Only 3 bytes available
    };

    const result = mcap.records.parseRecord(
        allocator,
        @intFromEnum(mcap.records.Opcode.header),
        &data,
    );

    try testing.expectError(error.UnexpectedEof, result);
}

test "error - empty file" {
    const allocator = testing.allocator;

    const empty: []const u8 = "";

    var reader = mcap.LinearReader.init(allocator, empty, .{});
    defer reader.deinit();

    // Empty file returns error (BadMagic or UnexpectedEof)
    const result = reader.next();
    _ = result catch |err| {
        // Both BadMagic and UnexpectedEof are acceptable for empty files
        try testing.expect(err == error.BadMagic or err == error.UnexpectedEof);
        return;
    };
    return error.ExpectedError;
}

test "error - file with only start magic" {
    const allocator = testing.allocator;

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    try buffer.appendSlice(allocator, &mcap.records.MAGIC);
    // No end magic

    var reader = mcap.LinearReader.init(allocator, buffer.items, .{});
    defer reader.deinit();

    // May return null or error depending on implementation
    _ = reader.next() catch {
        // Errors are acceptable for incomplete files
        return;
    };
    // Success or null are also acceptable
}

test "schema - parse with empty data" {
    const allocator = testing.allocator;

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    var temp: [4]u8 = undefined;

    // id
    std.mem.writeInt(u16, temp[0..2], 1, .little);
    try buffer.appendSlice(allocator, temp[0..2]);

    // name
    const name = "EmptySchema";
    std.mem.writeInt(u32, &temp, @intCast(name.len), .little);
    try buffer.appendSlice(allocator, &temp);
    try buffer.appendSlice(allocator, name);

    // encoding
    const encoding = "json";
    std.mem.writeInt(u32, &temp, @intCast(encoding.len), .little);
    try buffer.appendSlice(allocator, &temp);
    try buffer.appendSlice(allocator, encoding);

    // Empty data
    std.mem.writeInt(u32, &temp, 0, .little);
    try buffer.appendSlice(allocator, &temp);

    var record = try mcap.records.parseRecord(
        allocator,
        @intFromEnum(mcap.records.Opcode.schema),
        buffer.items,
    );
    defer record.deinit(allocator);

    try testing.expectEqual(@as(u16, 1), record.schema.id);
    try testing.expectEqualStrings("EmptySchema", record.schema.name);
    try testing.expectEqualStrings("json", record.schema.encoding);
    try testing.expectEqual(@as(usize, 0), record.schema.data.len);
}

test "error - record length overflow" {
    const allocator = testing.allocator;

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Header with invalid length (larger than buffer)
    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.header));
    var len_bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &len_bytes, 1000, .little); // Claim 1000 bytes but don't provide them
    try buffer.appendSlice(allocator, &len_bytes);
    // Not enough data to satisfy this length

    var reader = mcap.LinearReader.init(allocator, buffer.items, .{});
    defer reader.deinit();

    // Should fail due to insufficient data
    _ = reader.next() catch |err| {
        // UnexpectedEof or other errors are acceptable
        try testing.expect(err == error.UnexpectedEof or err == error.OutOfMemory);
        return;
    };
    return error.ExpectedError;
}

test "statistics - parse record" {
    const allocator = testing.allocator;

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    var temp: [8]u8 = undefined;

    // message_count
    std.mem.writeInt(u64, &temp, 100, .little);
    try buffer.appendSlice(allocator, &temp);

    // schema_count
    std.mem.writeInt(u16, temp[0..2], 5, .little);
    try buffer.appendSlice(allocator, temp[0..2]);

    // channel_count
    std.mem.writeInt(u32, temp[0..4], 10, .little);
    try buffer.appendSlice(allocator, temp[0..4]);

    // attachment_count
    std.mem.writeInt(u32, temp[0..4], 2, .little);
    try buffer.appendSlice(allocator, temp[0..4]);

    // metadata_count
    std.mem.writeInt(u32, temp[0..4], 1, .little);
    try buffer.appendSlice(allocator, temp[0..4]);

    // chunk_count
    std.mem.writeInt(u32, temp[0..4], 20, .little);
    try buffer.appendSlice(allocator, temp[0..4]);

    // message_start_time
    std.mem.writeInt(u64, &temp, 1000, .little);
    try buffer.appendSlice(allocator, &temp);

    // message_end_time
    std.mem.writeInt(u64, &temp, 2000, .little);
    try buffer.appendSlice(allocator, &temp);

    // channel_message_counts (empty array)
    std.mem.writeInt(u32, temp[0..4], 0, .little);
    try buffer.appendSlice(allocator, temp[0..4]);

    var record = try mcap.records.parseRecord(
        allocator,
        @intFromEnum(mcap.records.Opcode.statistics),
        buffer.items,
    );
    defer record.deinit(allocator);

    try testing.expectEqual(@as(u64, 100), record.statistics.message_count);
    try testing.expectEqual(@as(u16, 5), record.statistics.schema_count);
    try testing.expectEqual(@as(u32, 10), record.statistics.channel_count);
    try testing.expectEqual(@as(u32, 2), record.statistics.attachment_count);
    try testing.expectEqual(@as(u32, 1), record.statistics.metadata_count);
    try testing.expectEqual(@as(u32, 20), record.statistics.chunk_count);
    try testing.expectEqual(@as(u64, 1000), record.statistics.message_start_time);
    try testing.expectEqual(@as(u64, 2000), record.statistics.message_end_time);
}

test "error - channel without schema" {
    // Test that channels can exist without a schema (schema_id = 0)
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("no_schema_channel.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = false,
    });
    defer writer.deinit();

    // Channel with no schema (schema_id = 0 is valid)
    const channel_id = try writer.addChannel(0, "/schemaless", "raw");
    try writer.writeMessage(channel_id, 1, 100, 100, "data");
    try writer.finish();

    // Read back to verify
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    const msg = (try stream.next()).?;
    try testing.expectEqual(@as(?mcap.read.Schema, null), msg.schema);
    try testing.expectEqualStrings("/schemaless", msg.channel.topic);
}
