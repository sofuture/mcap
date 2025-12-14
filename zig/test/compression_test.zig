// Compression tests for MCAP

const std = @import("std");
const testing = std.testing;
const mcap = @import("mcap");

test "compression - roundtrip with no compression" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    // Write file without compression
    {
        const file = try tmpdir.dir.createFile("no_compression.mcap", .{ .read = true });
        defer file.close();

        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = true,
            .compression = .none,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema("test", "json", "{}");
        const channel_id = try writer.addChannel(schema_id, "/test", "json");
        try writer.writeMessage(channel_id, 1, 100, 100, "message1");
        try writer.writeMessage(channel_id, 2, 200, 200, "message2");
        try writer.finish();
    }

    // Read file back
    {
        const file = try tmpdir.dir.openFile("no_compression.mcap", .{});
        defer file.close();

        const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
        defer allocator.free(data);

        var stream = try mcap.MessageStream.init(allocator, data);
        defer stream.deinit();

        const msg1 = (try stream.next()) orelse return error.NoMessage;
        try testing.expectEqual(@as(u32, 1), msg1.sequence);
        try testing.expectEqualStrings("message1", msg1.data);

        const msg2 = (try stream.next()) orelse return error.NoMessage;
        try testing.expectEqual(@as(u32, 2), msg2.sequence);
        try testing.expectEqualStrings("message2", msg2.data);

        try testing.expectEqual(@as(?mcap.read.Message, null), try stream.next());
    }
}

test "compression - roundtrip with zstd" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    // Write file with zstd compression
    {
        const file = try tmpdir.dir.createFile("zstd.mcap", .{ .read = true });
        defer file.close();

        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = true,
            .compression = .zstd,
            .compression_level = 3,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema("test", "json", "{}");
        const channel_id = try writer.addChannel(schema_id, "/test", "json");

        // Write multiple messages to ensure chunking
        var i: u32 = 0;
        while (i < 100) : (i += 1) {
            var buf: [64]u8 = undefined;
            const msg = try std.fmt.bufPrint(&buf, "message{d}", .{i});
            try writer.writeMessage(channel_id, i, i * 100, i * 100, msg);
        }

        try writer.finish();
    }

    // Read file back
    {
        const file = try tmpdir.dir.openFile("zstd.mcap", .{});
        defer file.close();

        const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
        defer allocator.free(data);

        var stream = try mcap.MessageStream.init(allocator, data);
        defer stream.deinit();

        var count: u32 = 0;
        while (try stream.next()) |msg| {
            try testing.expectEqual(count, msg.sequence);
            count += 1;
        }
        try testing.expectEqual(@as(u32, 100), count);
    }
}

test "compression - roundtrip with lz4" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    // Write file with lz4 compression
    {
        const file = try tmpdir.dir.createFile("lz4.mcap", .{ .read = true });
        defer file.close();

        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = true,
            .compression = .lz4,
            .compression_level = 0,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema("test", "json", "{}");
        const channel_id = try writer.addChannel(schema_id, "/test", "json");

        // Write multiple messages to ensure chunking
        var i: u32 = 0;
        while (i < 100) : (i += 1) {
            var buf: [64]u8 = undefined;
            const msg = try std.fmt.bufPrint(&buf, "message{d}", .{i});
            try writer.writeMessage(channel_id, i, i * 100, i * 100, msg);
        }

        try writer.finish();
    }

    // Read file back
    {
        const file = try tmpdir.dir.openFile("lz4.mcap", .{});
        defer file.close();

        const data = try file.readToEndAlloc(allocator, 10 * 1024 * 1024);
        defer allocator.free(data);

        var stream = try mcap.MessageStream.init(allocator, data);
        defer stream.deinit();

        var count: u32 = 0;
        while (try stream.next()) |msg| {
            try testing.expectEqual(count, msg.sequence);
            count += 1;
        }
        try testing.expectEqual(@as(u32, 100), count);
    }
}

test "compression - multiple chunks with zstd" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const file = try tmpdir.dir.createFile("multi_chunk_zstd.mcap", .{ .read = true });
    defer file.close();

    var writer = try mcap.Writer.init(allocator, file, .{
        .use_chunks = true,
        .compression = .zstd,
        .chunk_size = 1024, // Small chunk size to force multiple chunks
    });
    defer writer.deinit();

    const schema_id = try writer.addSchema("test", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Write enough data to create multiple chunks
    var i: u32 = 0;
    while (i < 500) : (i += 1) {
        var buf: [128]u8 = undefined;
        const msg = try std.fmt.bufPrint(&buf, "this is a longer message number {d} with more content", .{i});
        try writer.writeMessage(channel_id, i, i * 100, i * 100, msg);
    }

    try writer.finish();

    // Read back and verify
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
    try testing.expectEqual(@as(u32, 500), count);
}

test "compression - compare sizes" {
    const allocator = testing.allocator;

    var tmpdir = testing.tmpDir(.{});
    defer tmpdir.cleanup();

    const test_data = "Hello, World! This is test data that should compress well. " ** 10;

    var sizes = std.AutoHashMap(mcap.compression.Compression, u64).init(allocator);
    defer sizes.deinit();

    // Test each compression method
    const compressions = [_]mcap.compression.Compression{ .none, .zstd, .lz4 };

    for (compressions) |comp| {
        const filename = switch (comp) {
            .none => "none_size.mcap",
            .zstd => "zstd_size.mcap",
            .lz4 => "lz4_size.mcap",
        };

        const file = try tmpdir.dir.createFile(filename, .{});
        defer file.close();

        var writer = try mcap.Writer.init(allocator, file, .{
            .use_chunks = true,
            .compression = comp,
            .chunk_size = 768 * 1024,
        });
        defer writer.deinit();

        const schema_id = try writer.addSchema("test", "json", "{}");
        const channel_id = try writer.addChannel(schema_id, "/test", "json");

        var i: u32 = 0;
        while (i < 100) : (i += 1) {
            try writer.writeMessage(channel_id, i, i * 100, i * 100, test_data);
        }

        try writer.finish();

        const stat = try file.stat();
        try sizes.put(comp, stat.size);
    }

    // Verify that compressed files are smaller than uncompressed
    const none_size = sizes.get(.none).?;
    const zstd_size = sizes.get(.zstd).?;
    const lz4_size = sizes.get(.lz4).?;

    try testing.expect(zstd_size < none_size);
    try testing.expect(lz4_size < none_size);
}
