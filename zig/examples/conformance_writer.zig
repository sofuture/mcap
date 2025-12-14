// MCAP conformance writer
// Creates an MCAP file based on JSON input for conformance testing

const std = @import("std");
const mcap = @import("mcap");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Read args
    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 2) {
        std.debug.print("Usage: {s} <output.mcap>\n", .{args[0]});
        return error.MissingArgument;
    }

    const output_file = args[1];

    // Create output file
    const file = try std.fs.cwd().createFile(output_file, .{});
    defer file.close();

    // Initialize writer
    var writer = try mcap.Writer.init(allocator, file, .{
        .profile = "conformance",
        .library = "mcap-zig",
        .use_chunks = true,
    });
    defer writer.deinit();

    // Create test data (simplified example)
    const schema_id = try writer.addSchema("test.Message", "json", "{}");
    const channel_id = try writer.addChannel(schema_id, "/test", "json");

    // Write test messages
    var i: u32 = 0;
    while (i < 10) : (i += 1) {
        const timestamp = i * 1000;
        try writer.writeMessage(channel_id, i, timestamp, timestamp, "test");
    }

    try writer.finish();

    std.debug.print("Conformance file written: {s}\n", .{output_file});
}
