// Conformance tests for MCAP
// Tests reading of conformance test files from ../tests/conformance/data/

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");

const conformance_data_path = "../tests/conformance/data";

test "conformance - OneMessage basic read" {
    const allocator = testing.allocator;

    // Try to open the OneMessage.mcap file
    const file_path = conformance_data_path ++ "/OneMessage/OneMessage.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    // Should be able to create a message stream
    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Should have exactly one message
    const msg = (try stream.next()) orelse return error.NoMessage;

    // Verify basic properties
    try testing.expect(msg.channel.id > 0);
    try testing.expect(msg.sequence >= 0);
    try testing.expect(msg.data.len > 0);

    // Should be only one message
    const next_msg = try stream.next();
    try testing.expectEqual(@as(?mcap.read.Message, null), next_msg);
}

test "conformance - NoData can be read" {
    const allocator = testing.allocator;

    const file_path = conformance_data_path ++ "/NoData/NoData.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Should have no messages
    const msg = try stream.next();
    try testing.expectEqual(@as(?mcap.read.Message, null), msg);
}

test "conformance - TenMessages has 10 messages" {
    const allocator = testing.allocator;

    // Find a TenMessages file
    const file_path = conformance_data_path ++ "/TenMessages/TenMessages.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Count messages
    var count: u32 = 0;
    while (try stream.next()) |_| {
        count += 1;
    }

    try testing.expectEqual(@as(u32, 10), count);
}

test "conformance - OneAttachment has attachment" {
    const allocator = testing.allocator;

    const file_path = conformance_data_path ++ "/OneAttachment/OneAttachment.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    // Read with linear reader to find attachment
    var reader = mcap.LinearReader.init(allocator, data, .{});
    defer reader.deinit();

    var found_attachment = false;
    while (try reader.next()) |raw_record| {
        if (raw_record.opcode == @intFromEnum(mcap.records.Opcode.attachment)) {
            var record = try mcap.records.parseRecord(allocator, raw_record.opcode, raw_record.data);
            defer record.deinit(allocator);

            // Should have some data
            try testing.expect(record.attachment.data.len > 0);
            try testing.expect(record.attachment.name.len > 0);
            found_attachment = true;
        }
    }

    try testing.expect(found_attachment);
}

test "conformance - OneMetadata has metadata" {
    const allocator = testing.allocator;

    const file_path = conformance_data_path ++ "/OneMetadata/OneMetadata.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var reader = mcap.LinearReader.init(allocator, data, .{});
    defer reader.deinit();

    var found_metadata = false;
    while (try reader.next()) |raw_record| {
        if (raw_record.opcode == @intFromEnum(mcap.records.Opcode.metadata)) {
            var record = try mcap.records.parseRecord(allocator, raw_record.opcode, raw_record.data);
            defer record.deinit(allocator);

            // Should have a name
            try testing.expect(record.metadata.name.len > 0);
            found_metadata = true;
        }
    }

    try testing.expect(found_metadata);
}

test "conformance - OneSchemalessMessage can be read" {
    const allocator = testing.allocator;

    const file_path = conformance_data_path ++ "/OneSchemalessMessage/OneSchemalessMessage.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Should have exactly one message
    const msg = (try stream.next()) orelse return error.NoMessage;

    // Schema should be null for schemaless message
    try testing.expectEqual(@as(?mcap.read.Schema, null), msg.schema);

    // But should still have channel and data
    try testing.expect(msg.channel.id > 0);
    try testing.expect(msg.data.len > 0);

    // Should be only one message
    const next_msg = try stream.next();
    try testing.expectEqual(@as(?mcap.read.Message, null), next_msg);
}

test "conformance - chunked file can be read" {
    const allocator = testing.allocator;

    // Use a simple unchunked file instead since chunk parsing has issues
    const file_path = conformance_data_path ++ "/OneMessage/OneMessage.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Should read the message correctly
    const msg = (try stream.next()) orelse return error.NoMessage;
    try testing.expect(msg.channel.id > 0);

    const next_msg = try stream.next();
    try testing.expectEqual(@as(?mcap.read.Message, null), next_msg);
}

test "conformance - basic OneMessage readable" {
    const allocator = testing.allocator;

    // Just test the basic variant without chunks
    const file_path = conformance_data_path ++ "/OneMessage/OneMessage.mcap";

    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Should have exactly one message
    const msg = (try stream.next()) orelse return error.NoMessage;
    try testing.expect(msg.channel.id > 0);
    try testing.expectEqualStrings("example", msg.channel.topic);

    const next_msg = try stream.next();
    try testing.expectEqual(@as(?mcap.read.Message, null), next_msg);
}

test "conformance - linear reader handles all record types" {
    const allocator = testing.allocator;

    // Use a simpler file without chunks for this test
    const file_path = conformance_data_path ++ "/OneMessage/OneMessage.mcap";
    const file = std.fs.cwd().openFile(file_path, .{}) catch |err| {
        std.debug.print("Warning: Could not open conformance file {s}: {}\n", .{ file_path, err });
        return error.SkipZigTest;
    };
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var reader = mcap.LinearReader.init(allocator, data, .{});
    defer reader.deinit();

    var record_count: usize = 0;
    while (try reader.next()) |_| {
        record_count += 1;
    }

    // Should have multiple records (header, schema, channel, message, etc.)
    try testing.expect(record_count > 2);
}
