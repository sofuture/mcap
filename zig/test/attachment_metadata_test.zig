// Attachment and metadata tests for MCAP

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");

test "attachment - parse attachment record" {
    const allocator = testing.allocator;

    // Manually construct attachment record data
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    var temp: [8]u8 = undefined;

    // log_time
    std.mem.writeInt(u64, &temp, 12345, .little);
    try buffer.appendSlice(allocator, &temp);

    // create_time
    std.mem.writeInt(u64, &temp, 12340, .little);
    try buffer.appendSlice(allocator, &temp);

    // name
    const name = "myFile.txt";
    std.mem.writeInt(u32, temp[0..4], @intCast(name.len), .little);
    try buffer.appendSlice(allocator, temp[0..4]);
    try buffer.appendSlice(allocator, name);

    // media_type
    const media_type = "text/plain";
    std.mem.writeInt(u32, temp[0..4], @intCast(media_type.len), .little);
    try buffer.appendSlice(allocator, temp[0..4]);
    try buffer.appendSlice(allocator, media_type);

    // data
    const data = "Hello, World!";
    std.mem.writeInt(u64, &temp, @intCast(data.len), .little);
    try buffer.appendSlice(allocator, &temp);
    try buffer.appendSlice(allocator, data);

    // crc
    std.mem.writeInt(u32, temp[0..4], 0x12345678, .little);
    try buffer.appendSlice(allocator, temp[0..4]);

    // Parse the attachment record
    var record = try mcap.records.parseRecord(
        allocator,
        @intFromEnum(mcap.records.Opcode.attachment),
        buffer.items,
    );
    defer record.deinit(allocator);

    try testing.expectEqual(@as(u64, 12345), record.attachment.log_time);
    try testing.expectEqual(@as(u64, 12340), record.attachment.create_time);
    try testing.expectEqualStrings("myFile.txt", record.attachment.name);
    try testing.expectEqualStrings("text/plain", record.attachment.media_type);
    try testing.expectEqualStrings("Hello, World!", record.attachment.data);
    try testing.expectEqual(@as(u32, 0x12345678), record.attachment.crc);
}

test "attachment - parse attachment index record" {
    const allocator = testing.allocator;

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    var temp: [8]u8 = undefined;

    // offset
    std.mem.writeInt(u64, &temp, 1000, .little);
    try buffer.appendSlice(allocator, &temp);

    // length
    std.mem.writeInt(u64, &temp, 500, .little);
    try buffer.appendSlice(allocator, &temp);

    // log_time
    std.mem.writeInt(u64, &temp, 12345, .little);
    try buffer.appendSlice(allocator, &temp);

    // create_time
    std.mem.writeInt(u64, &temp, 12340, .little);
    try buffer.appendSlice(allocator, &temp);

    // data_size
    std.mem.writeInt(u64, &temp, 13, .little);
    try buffer.appendSlice(allocator, &temp);

    // name
    const name = "myFile.txt";
    std.mem.writeInt(u32, temp[0..4], @intCast(name.len), .little);
    try buffer.appendSlice(allocator, temp[0..4]);
    try buffer.appendSlice(allocator, name);

    // media_type
    const media_type = "text/plain";
    std.mem.writeInt(u32, temp[0..4], @intCast(media_type.len), .little);
    try buffer.appendSlice(allocator, temp[0..4]);
    try buffer.appendSlice(allocator, media_type);

    var record = try mcap.records.parseRecord(
        allocator,
        @intFromEnum(mcap.records.Opcode.attachment_index),
        buffer.items,
    );
    defer record.deinit(allocator);

    try testing.expectEqual(@as(u64, 1000), record.attachment_index.offset);
    try testing.expectEqual(@as(u64, 500), record.attachment_index.length);
    try testing.expectEqual(@as(u64, 12345), record.attachment_index.log_time);
    try testing.expectEqual(@as(u64, 12340), record.attachment_index.create_time);
    try testing.expectEqual(@as(u64, 13), record.attachment_index.data_size);
    try testing.expectEqualStrings("myFile.txt", record.attachment_index.name);
    try testing.expectEqualStrings("text/plain", record.attachment_index.media_type);
}

test "metadata - parse metadata record" {
    const allocator = testing.allocator;

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    var temp: [4]u8 = undefined;

    // name
    const name = "myMetadata";
    std.mem.writeInt(u32, &temp, @intCast(name.len), .little);
    try buffer.appendSlice(allocator, &temp);
    try buffer.appendSlice(allocator, name);

    // metadata map (2 entries: foo=bar, key=value)
    const map_data = [_]u8{
        24,  0,   0,   0, // map length = 24 (3+5+3+3 + 4*4)
        3,   0,   0,   0,
        'f', 'o', 'o', 3,
        0,   0,   0,   'b',
        'a', 'r', 3,   0,
        0,   0,   'k', 'e',
        'y', 5,   0,   0,
        0,   'v', 'a', 'l',
        'u', 'e',
    };
    try buffer.appendSlice(allocator, &map_data);

    var record = try mcap.records.parseRecord(
        allocator,
        @intFromEnum(mcap.records.Opcode.metadata),
        buffer.items,
    );
    defer record.deinit(allocator);

    try testing.expectEqualStrings("myMetadata", record.metadata.name);
    try testing.expectEqual(@as(usize, 2), record.metadata.metadata.len);

    // Check metadata entries exist
    var found_foo = false;
    var found_key = false;
    for (record.metadata.metadata) |entry| {
        if (std.mem.eql(u8, entry.key, "foo")) {
            try testing.expectEqualStrings("bar", entry.value);
            found_foo = true;
        }
        if (std.mem.eql(u8, entry.key, "key")) {
            try testing.expectEqualStrings("value", entry.value);
            found_key = true;
        }
    }
    try testing.expect(found_foo);
    try testing.expect(found_key);
}

test "metadata - parse metadata index record" {
    const allocator = testing.allocator;

    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    var temp: [8]u8 = undefined;

    // offset
    std.mem.writeInt(u64, &temp, 2000, .little);
    try buffer.appendSlice(allocator, &temp);

    // length
    std.mem.writeInt(u64, &temp, 100, .little);
    try buffer.appendSlice(allocator, &temp);

    // name
    const name = "myMetadata";
    std.mem.writeInt(u32, temp[0..4], @intCast(name.len), .little);
    try buffer.appendSlice(allocator, temp[0..4]);
    try buffer.appendSlice(allocator, name);

    var record = try mcap.records.parseRecord(
        allocator,
        @intFromEnum(mcap.records.Opcode.metadata_index),
        buffer.items,
    );
    defer record.deinit(allocator);

    try testing.expectEqual(@as(u64, 2000), record.metadata_index.offset);
    try testing.expectEqual(@as(u64, 100), record.metadata_index.length);
    try testing.expectEqualStrings("myMetadata", record.metadata_index.name);
}

test "attachment - read from linear reader" {
    const allocator = testing.allocator;

    // Build MCAP file with attachment
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    // Start magic
    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Header
    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.header));
    var len_bytes: [8]u8 = undefined;
    const header_data = [_]u8{
        0, 0, 0, 0, // empty profile
        0, 0, 0, 0, // empty library
    };
    std.mem.writeInt(u64, &len_bytes, header_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &header_data);

    // Attachment record
    var attach_data: std.ArrayList(u8) = .{};
    defer attach_data.deinit(allocator);

    var temp: [8]u8 = undefined;
    std.mem.writeInt(u64, &temp, 100, .little);
    try attach_data.appendSlice(allocator, &temp); // log_time
    std.mem.writeInt(u64, &temp, 99, .little);
    try attach_data.appendSlice(allocator, &temp); // create_time

    const name = "test.txt";
    std.mem.writeInt(u32, temp[0..4], @intCast(name.len), .little);
    try attach_data.appendSlice(allocator, temp[0..4]);
    try attach_data.appendSlice(allocator, name);

    const media_type = "text/plain";
    std.mem.writeInt(u32, temp[0..4], @intCast(media_type.len), .little);
    try attach_data.appendSlice(allocator, temp[0..4]);
    try attach_data.appendSlice(allocator, media_type);

    const data = "content";
    std.mem.writeInt(u64, &temp, @intCast(data.len), .little);
    try attach_data.appendSlice(allocator, &temp);
    try attach_data.appendSlice(allocator, data);

    std.mem.writeInt(u32, temp[0..4], 0, .little);
    try attach_data.appendSlice(allocator, temp[0..4]); // crc

    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.attachment));
    std.mem.writeInt(u64, &len_bytes, attach_data.items.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, attach_data.items);

    // End magic
    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Read with LinearReader
    var reader = mcap.LinearReader.init(allocator, buffer.items, .{});
    defer reader.deinit();

    var found_attachment = false;
    while (try reader.next()) |raw_record| {
        if (raw_record.opcode == @intFromEnum(mcap.records.Opcode.attachment)) {
            var record = try mcap.records.parseRecord(allocator, raw_record.opcode, raw_record.data);
            defer record.deinit(allocator);

            try testing.expectEqual(@as(u64, 100), record.attachment.log_time);
            try testing.expectEqual(@as(u64, 99), record.attachment.create_time);
            try testing.expectEqualStrings("test.txt", record.attachment.name);
            try testing.expectEqualStrings("text/plain", record.attachment.media_type);
            try testing.expectEqualStrings("content", record.attachment.data);
            found_attachment = true;
        }
    }
    try testing.expect(found_attachment);
}

test "metadata - read from linear reader" {
    const allocator = testing.allocator;

    // Build MCAP file with metadata
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    // Start magic
    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Header
    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.header));
    var len_bytes: [8]u8 = undefined;
    const header_data = [_]u8{
        0, 0, 0, 0,
        0, 0, 0, 0,
    };
    std.mem.writeInt(u64, &len_bytes, header_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &header_data);

    // Metadata record
    var meta_data: std.ArrayList(u8) = .{};
    defer meta_data.deinit(allocator);

    const name = "config";
    var temp: [4]u8 = undefined;
    std.mem.writeInt(u32, &temp, @intCast(name.len), .little);
    try meta_data.appendSlice(allocator, &temp);
    try meta_data.appendSlice(allocator, name);

    // Empty metadata map
    std.mem.writeInt(u32, &temp, 0, .little);
    try meta_data.appendSlice(allocator, &temp);

    try buffer.append(allocator, @intFromEnum(mcap.records.Opcode.metadata));
    var len8: [8]u8 = undefined;
    std.mem.writeInt(u64, &len8, meta_data.items.len, .little);
    try buffer.appendSlice(allocator, &len8);
    try buffer.appendSlice(allocator, meta_data.items);

    // End magic
    try buffer.appendSlice(allocator, &mcap.records.MAGIC);

    // Read with LinearReader
    var reader = mcap.LinearReader.init(allocator, buffer.items, .{});
    defer reader.deinit();

    var found_metadata = false;
    while (try reader.next()) |raw_record| {
        if (raw_record.opcode == @intFromEnum(mcap.records.Opcode.metadata)) {
            var record = try mcap.records.parseRecord(allocator, raw_record.opcode, raw_record.data);
            defer record.deinit(allocator);

            try testing.expectEqualStrings("config", record.metadata.name);
            found_metadata = true;
        }
    }
    try testing.expect(found_metadata);
}
