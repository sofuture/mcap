// MCAP conformance reader
// Reads an MCAP file and outputs JSON for conformance testing

const std = @import("std");
const mcap = @import("mcap");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Read filename from args
    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len < 2) {
        std.debug.print("Usage: {s} <input.mcap>\n", .{args[0]});
        return error.MissingArgument;
    }

    const input_file = args[1];

    // Read MCAP file
    const file = try std.fs.cwd().openFile(input_file, .{});
    defer file.close();

    const data = try file.readToEndAlloc(allocator, 1024 * 1024 * 1024); // Max 1GB
    defer allocator.free(data);

    // Create linear reader
    var reader = mcap.LinearReader.init(allocator, data, .{});
    defer reader.deinit();

    // Output JSON for conformance testing (to stderr since debug.print uses stderr)
    std.debug.print("{{\n", .{});
    std.debug.print("  \"records\": [\n", .{});

    var first = true;
    while (try reader.next()) |record| {
        if (!first) {
            std.debug.print(",\n", .{});
        }
        first = false;

        // Output basic record info (simplified for now)
        std.debug.print("    {{\"opcode\": {d}, \"length\": {d}}}", .{
            record.opcode,
            record.data.len,
        });
    }

    std.debug.print("\n  ]\n", .{});
    std.debug.print("}}\n", .{});
}
