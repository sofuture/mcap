// MCAP cat example
// Reads and displays contents of an MCAP file

const std = @import("std");
const mcap = @import("mcap");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Get filename from args
    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 2) {
        std.debug.print("Usage: {s} <mcap-file>\n", .{args[0]});
        return;
    }

    const filename = args[1];

    // Read file into memory
    const file = try std.fs.cwd().openFile(filename, .{});
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 100 * 1024 * 1024); // Max 100MB
    defer allocator.free(data);

    std.debug.print("Reading MCAP file: {s}\n", .{filename});
    std.debug.print("File size: {} bytes\n\n", .{data.len});

    // Create message stream
    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Read and display messages
    var message_count: usize = 0;
    while (try stream.next()) |msg| {
        message_count += 1;

        std.debug.print("Message #{d}\n", .{message_count});
        std.debug.print("  Channel: {d} ({s})\n", .{ msg.channel.id, msg.channel.topic });
        std.debug.print("  Sequence: {d}\n", .{msg.sequence});
        std.debug.print("  Log time: {d}\n", .{msg.log_time});
        std.debug.print("  Publish time: {d}\n", .{msg.publish_time});
        std.debug.print("  Data size: {d} bytes\n", .{msg.data.len});

        // Show first 64 bytes of data
        const show_len = @min(msg.data.len, 64);
        std.debug.print("  Data: {s}...\n\n", .{msg.data[0..show_len]});
    }

    std.debug.print("Total messages read: {d}\n", .{message_count});
}
