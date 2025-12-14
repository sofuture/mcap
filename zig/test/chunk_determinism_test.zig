// Chunk management and determinism tests for MCAP

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");

test "chunk - multiple chunks created" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("multi_chunk.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = true,
        .chunk_size = 1024, // Small chunk size to force multiple chunks
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Write enough messages to create multiple chunks
    var i: u32 = 0;
    while (i < 200) : (i += 1) {
        var buf: [128]u8 = undefined;
        const msg = try std.fmt.bufPrint(&buf, "Message number {d} with some additional content", .{i});
        try writer.writeMessage(channel_id, i, i * 100, i * 100, msg);
    }

    try writer.finish();

    // Read back and verify all messages
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    var count: u32 = 0;
    while (try stream.next()) |msg| {
        try testing.expectEqual(count, msg.sequence);
        count += 1;
    }
    try testing.expectEqual(@as(u32, 200), count);
}

test "chunk - single message per chunk" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("single_msg_chunk.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = true,
        .chunk_size = 100, // Very small to force one message per chunk
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Write a few messages
    try writer.writeMessage(channel_id, 1, 100, 100, "msg1");
    try writer.writeMessage(channel_id, 2, 200, 200, "msg2");
    try writer.writeMessage(channel_id, 3, 300, 300, "msg3");

    try writer.finish();

    // Read back and verify
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    var count: u32 = 0;
    while (try stream.next()) |_| {
        count += 1;
    }
    try testing.expectEqual(@as(u32, 3), count);
}

test "chunk - no chunks mode" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("no_chunks.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = false, // Disable chunking
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    var i: u32 = 0;
    while (i < 50) : (i += 1) {
        try writer.writeMessage(channel_id, i, i * 100, i * 100, "test");
    }

    try writer.finish();

    // Read back and verify
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    var count: u32 = 0;
    while (try stream.next()) |_| {
        count += 1;
    }
    try testing.expectEqual(@as(u32, 50), count);
}

test "chunk - large messages" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("large_msgs.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = true,
        .chunk_size = 10 * 1024, // 10KB chunks
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Create large messages (larger than chunk size)
    const large_msg = [_]u8{'X'} ** (20 * 1024); // 20KB message

    try writer.writeMessage(channel_id, 1, 100, 100, &large_msg);
    try writer.writeMessage(channel_id, 2, 200, 200, &large_msg);

    try writer.finish();

    // Read back and verify
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    const msg1 = (try stream.next()).?;
    try testing.expectEqual(@as(u32, 1), msg1.sequence);
    try testing.expectEqual(@as(usize, 20 * 1024), msg1.data.len);

    const msg2 = (try stream.next()).?;
    try testing.expectEqual(@as(u32, 2), msg2.sequence);
    try testing.expectEqual(@as(usize, 20 * 1024), msg2.data.len);
}

test "determinism - identical output for same input" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const TestData = struct {
        schema_name: []const u8,
        channel_topic: []const u8,
        messages: []const []const u8,
    };

    const test_data = TestData{
        .schema_name = "TestSchema",
        .channel_topic = "/test/topic",
        .messages = &[_][]const u8{
            "message1",
            "message2",
            "message3",
        },
    };

    var hash1: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    var hash2: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;

    // Write first file
    {
        const file = try tmpdir.dir.createFile("file1.mcap", .{ .read = true });
        defer file.close();

        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = true,
            .compression = .none,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema(test_data.schema_name, "json", "{}");
        const channel_id = try writer.addChannel(schema_id, test_data.channel_topic, "json");

        for (test_data.messages, 0..) |msg, i| {
            try writer.writeMessage(channel_id, @intCast(i), i * 100, i * 100, msg);
        }

        try writer.finish();

        try file.seekTo(0);
        const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
        defer allocator.free(data);

        std.crypto.hash.sha2.Sha256.hash(data, &hash1, .{});
    }

    // Write second file with same data
    {
        const file = try tmpdir.dir.createFile("file2.mcap", .{ .read = true });
        defer file.close();

        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = true,
            .compression = .none,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema(test_data.schema_name, "json", "{}");
        const channel_id = try writer.addChannel(schema_id, test_data.channel_topic, "json");

        for (test_data.messages, 0..) |msg, i| {
            try writer.writeMessage(channel_id, @intCast(i), i * 100, i * 100, msg);
        }

        try writer.finish();

        try file.seekTo(0);
        const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
        defer allocator.free(data);

        std.crypto.hash.sha2.Sha256.hash(data, &hash2, .{});
    }

    // Hashes should match
    try testing.expectEqualSlices(u8, &hash1, &hash2);
}

test "determinism - multiple writes produce same output" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    var hashes: [5][std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;

    // Write same file 5 times
    var iteration: usize = 0;
    while (iteration < 5) : (iteration += 1) {
        var filename_buf: [32]u8 = undefined;
        const filename = try std.fmt.bufPrint(&filename_buf, "iter{d}.mcap", .{iteration});

        const file = try tmpdir.dir.createFile(filename, .{ .read = true });
        defer file.close();

        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = false,
            .compression = .none,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema("schema", "json", "{}");
        const channel_id = try writer.addChannel(schema_id, "/topic", "json");

        var i: u32 = 0;
        while (i < 10) : (i += 1) {
            try writer.writeMessage(channel_id, i, i * 100, i * 100, "data");
        }

        try writer.finish();

        try file.seekTo(0);
        const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
        defer allocator.free(data);

        std.crypto.hash.sha2.Sha256.hash(data, &hashes[iteration], .{});
    }

    // All hashes should be identical
    var i: usize = 1;
    while (i < 5) : (i += 1) {
        try testing.expectEqualSlices(u8, &hashes[0], &hashes[i]);
    }
}

test "chunk - time range tracking" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("time_range.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = true,
        .chunk_size = 1024,
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Write messages with different timestamps
    try writer.writeMessage(channel_id, 1, 1000, 1000, "msg1");
    try writer.writeMessage(channel_id, 2, 2000, 2000, "msg2");
    try writer.writeMessage(channel_id, 3, 3000, 3000, "msg3");

    try writer.finish();

    // Read back and verify timestamps are preserved
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    const msg1 = (try stream.next()).?;
    try testing.expectEqual(@as(u64, 1000), msg1.log_time);

    const msg2 = (try stream.next()).?;
    try testing.expectEqual(@as(u64, 2000), msg2.log_time);

    const msg3 = (try stream.next()).?;
    try testing.expectEqual(@as(u64, 3000), msg3.log_time);
}

test "chunk - mixed small and large messages" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("mixed_msgs.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = true,
        .chunk_size = 5 * 1024,
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Small message
    try writer.writeMessage(channel_id, 1, 100, 100, "small");

    // Large message
    const large = [_]u8{'L'} ** (10 * 1024);
    try writer.writeMessage(channel_id, 2, 200, 200, &large);

    // Small message
    try writer.writeMessage(channel_id, 3, 300, 300, "small");

    try writer.finish();

    // Read back and verify all messages
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 20 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    const msg1 = (try stream.next()).?;
    try testing.expectEqual(@as(u32, 1), msg1.sequence);
    try testing.expectEqualStrings("small", msg1.data);

    const msg2 = (try stream.next()).?;
    try testing.expectEqual(@as(u32, 2), msg2.sequence);
    try testing.expectEqual(@as(usize, 10 * 1024), msg2.data.len);

    const msg3 = (try stream.next()).?;
    try testing.expectEqual(@as(u32, 3), msg3.sequence);
    try testing.expectEqualStrings("small", msg3.data);
}
