// Unit tests for records.zig

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");
const records = mcap.records;

test "parse header record" {
    const allocator = testing.allocator;

    const data = [_]u8{
        4, 0, 0, 0, 't', 'e', 's', 't', // profile
        3, 0, 0, 0, 'z', 'i', 'g', // library
    };

    var record = try records.parseRecord(allocator, @intFromEnum(records.Opcode.header), &data);
    defer record.deinit(allocator);

    try testing.expectEqualStrings("test", record.header.profile);
    try testing.expectEqualStrings("zig", record.header.library);
}

test "parse footer record" {
    const allocator = testing.allocator;

    var data: [20]u8 = undefined;
    std.mem.writeInt(u64, data[0..8], 12345, .little);
    std.mem.writeInt(u64, data[8..16], 67890, .little);
    std.mem.writeInt(u32, data[16..20], 0xABCDEF00, .little);

    var record = try records.parseRecord(allocator, @intFromEnum(records.Opcode.footer), &data);
    defer record.deinit(allocator);

    try testing.expectEqual(@as(u64, 12345), record.footer.summary_start);
    try testing.expectEqual(@as(u64, 67890), record.footer.summary_offset_start);
    try testing.expectEqual(@as(u32, 0xABCDEF00), record.footer.summary_crc);
}

test "magic bytes match spec" {
    try testing.expectEqualSlices(u8, &records.MAGIC, "\x89MCAP0\r\n");
}

test "parse message record" {
    const allocator = testing.allocator;

    var data: std.ArrayList(u8) = .{};
    defer data.deinit(allocator);

    try data.writer(allocator).writeInt(u16, 42, .little); // channel_id
    try data.writer(allocator).writeInt(u32, 100, .little); // sequence
    try data.writer(allocator).writeInt(u64, 1000, .little); // log_time
    try data.writer(allocator).writeInt(u64, 1001, .little); // publish_time
    try data.appendSlice(allocator, "test data");

    var record = try records.parseRecord(allocator, @intFromEnum(records.Opcode.message), data.items);
    defer record.deinit(allocator);

    try testing.expectEqual(@as(u16, 42), record.message.channel_id);
    try testing.expectEqual(@as(u32, 100), record.message.sequence);
    try testing.expectEqual(@as(u64, 1000), record.message.log_time);
    try testing.expectEqual(@as(u64, 1001), record.message.publish_time);
    try testing.expectEqualStrings("test data", record.message.data);
}
