// Main MCAP library module
// This serves as the public API entry point

const std = @import("std");

// Re-export core modules
pub const records = @import("records.zig");
pub const read = @import("read.zig");
pub const write = @import("write.zig");
pub const compression = @import("compression/compression.zig");

// Re-export commonly used types for convenience
pub const OwnedRecord = records.OwnedRecord;
pub const MessageStream = read.MessageStream;
pub const Writer = write.Writer;
pub const LinearReader = @import("sans_io/linear_reader.zig").LinearReader;
pub const IndexedReader = @import("sans_io/indexed_reader.zig").IndexedReader;
pub const SummaryReader = @import("sans_io/summary_reader.zig").SummaryReader;

// Version information
pub const version = "0.1.0";

test {
    // Reference all modules to ensure they compile
    std.testing.refAllDecls(@This());
}
