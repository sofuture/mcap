// Simple MCAP writer example
// Demonstrates basic usage of the MCAP library for writing

const std = @import("std");
const mcap = @import("mcap");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Create output file
    const file = try std.fs.cwd().createFile("output.mcap", .{});
    defer file.close();

    // Initialize MCAP writer
    var writer = try mcap.Writer.init(allocator, file, .{
        .profile = "example",
        .use_chunks = true,
        .compression = .none, // Can use .zstd or .lz4 if compiled with support
    });
    defer writer.deinit();

    // Add a schema
    const schema_id = try writer.addSchema("example.Pose", "json",
        \\{"type":"object","properties":{"x":{"type":"number"},"y":{"type":"number"}}}
    );

    // Add a channel
    const channel_id = try writer.addChannel(
        schema_id,
        "/robot/pose",
        "json",
    );

    // Write some messages
    const start_time = std.time.nanoTimestamp();
    var i: u32 = 0;
    while (i < 100) : (i += 1) {
        const timestamp = @as(u64, @intCast(start_time)) + i * 1000000; // 1ms apart

        const message_data = try std.fmt.allocPrint(
            allocator,
            "{{\"x\":{d:.2},\"y\":{d:.2}}}",
            .{ @as(f32, @floatFromInt(i)) * 0.1, @as(f32, @floatFromInt(i)) * 0.2 },
        );
        defer allocator.free(message_data);

        try writer.writeMessage(
            channel_id,
            i,
            timestamp,
            timestamp,
            message_data,
        );
    }

    // Finalize the file
    try writer.finish();

    std.debug.print("Successfully wrote MCAP file to output.mcap\n", .{});
    std.debug.print("Messages written: 100\n", .{});
}
