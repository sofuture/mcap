// Unit tests for write APIs

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");

test "writer - create basic file" {
    const allocator = testing.allocator;

    // Create temp file
    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("test.mcap", .{ .read = true });
    defer file.close();

    // Create writer
    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = false,
    });
    defer writer.deinit();

    // Add schema and channel
    const schema_id = try writer.addSchema("example", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Write messages
    try writer.writeMessage(channel_id, 1, 100, 100, "msg1");
    try writer.writeMessage(channel_id, 2, 200, 200, "msg2");

    // Finish
    try writer.finish();

    // Verify file was created and has content
    const stat = try file.stat();
    try testing.expect(stat.size > 16); // At least magic bytes
}

test "writer - with chunks" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("chunked.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = true,
        .chunk_size = 1024,
        .compression = .none,
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/data", "json");

    // Write several messages
    var i: u32 = 0;
    while (i < 10) : (i += 1) {
        try writer.writeMessage(channel_id, i, i * 100, i * 100, "test message data");
    }

    try writer.finish();

    const stat = try file.stat();
    try testing.expect(stat.size > 16);
}

test "writer then reader roundtrip" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("roundtrip.mcap", .{ .read = true });
    defer file.close();

    // Write
    {
        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = false,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema("test", "json", "{}");
        const channel_id = try writer.addChannel(schema_id, "/test", "json");
        try writer.writeMessage(channel_id, 1, 42, 43, "hello world");
        try writer.finish();
    }

    // Read back
    try file.seekTo(0);
    const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
    defer allocator.free(data);

    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    const msg = (try stream.next()) orelse return error.NoMessage;
    try testing.expectEqual(@as(u64, 42), msg.log_time);
    try testing.expectEqual(@as(u64, 43), msg.publish_time);
    try testing.expectEqualStrings("hello world", msg.data);
}
