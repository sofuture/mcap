// Sans-I/O summary reader
// Based on rust/src/sans_io/summary_reader.rs
// Reads the summary section from the end of an MCAP file

const std = @import("std");
const Allocator = std.mem.Allocator;
const records = @import("../records.zig");
const LinearReader = @import("linear_reader.zig").LinearReader;

pub const SummaryError = error{
    BadMagic,
    BadFooter,
    UnexpectedEof,
    InvalidRecord,
    OutOfMemory,
    NoSummary,
    RecordTooShort,
    BadChunkCrc,
    BadDataCrc,
    UnexpectedChunkRecord,
    InvalidUtf8,
    Overflow,
    UnsupportedCompression,
    DecompressionFailed,
    InvalidCompression,
    CompressionFailed,
};

const FOOTER_SIZE = 1 + 8 + 20; // opcode + length + footer data
const END_MAGIC_SIZE = 8;

/// Options for the summary reader
pub const SummaryReaderOptions = struct {
    /// Skip CRC validation
    skip_crc_validation: bool = false,
};

/// Summary information from an MCAP file
pub const Summary = struct {
    channels: []ChannelInfo,
    schemas: []SchemaInfo,
    statistics: ?records.OwnedStatistics,

    allocator: Allocator,

    pub fn deinit(self: *Summary) void {
        for (self.channels) |*ch| {
            self.allocator.free(ch.topic);
            self.allocator.free(ch.message_encoding);
        }
        self.allocator.free(self.channels);

        for (self.schemas) |*sch| {
            self.allocator.free(sch.name);
            self.allocator.free(sch.encoding);
        }
        self.allocator.free(self.schemas);

        if (self.statistics) |*stats| {
            stats.deinit(self.allocator);
        }
    }
};

pub const ChannelInfo = struct {
    id: u16,
    schema_id: u16,
    topic: []u8,
    message_encoding: []u8,
};

pub const SchemaInfo = struct {
    id: u16,
    name: []u8,
    encoding: []u8,
};

/// Reads summary section from MCAP file
pub const SummaryReader = struct {
    allocator: Allocator,
    data: []const u8,
    options: SummaryReaderOptions,

    pub fn init(allocator: Allocator, data: []const u8, options: SummaryReaderOptions) SummaryReader {
        return .{
            .allocator = allocator,
            .data = data,
            .options = options,
        };
    }

    /// Read and parse the summary section
    pub fn readSummary(self: *SummaryReader) SummaryError!Summary {
        // Check minimum file size
        if (self.data.len < records.MAGIC.len + FOOTER_SIZE + END_MAGIC_SIZE) {
            return error.UnexpectedEof;
        }

        // Verify start magic
        if (!std.mem.eql(u8, self.data[0..8], &records.MAGIC)) {
            return error.BadMagic;
        }

        // Verify end magic
        const end_magic_pos = self.data.len - END_MAGIC_SIZE;
        if (!std.mem.eql(u8, self.data[end_magic_pos..], &records.MAGIC)) {
            return error.BadMagic;
        }

        // Read footer (before end magic)
        const footer_pos = self.data.len - END_MAGIC_SIZE - FOOTER_SIZE;
        const footer_opcode = self.data[footer_pos];
        if (footer_opcode != @intFromEnum(records.Opcode.footer)) {
            return error.BadFooter;
        }

        // Parse footer
        const footer_data = self.data[footer_pos + 1 + 8 .. footer_pos + FOOTER_SIZE];
        var footer_record = records.parseRecord(
            self.allocator,
            @intFromEnum(records.Opcode.footer),
            footer_data,
        ) catch return error.InvalidRecord;
        defer footer_record.deinit(self.allocator);

        const footer = footer_record.footer;

        // If no summary, return empty
        if (footer.summary_start == 0) {
            return Summary{
                .channels = &.{},
                .schemas = &.{},
                .statistics = null,
                .allocator = self.allocator,
            };
        }

        // Read summary section
        return try self.parseSummarySection(footer.summary_start, footer_pos);
    }

    fn parseSummarySection(self: *SummaryReader, summary_start: u64, summary_end: usize) SummaryError!Summary {
        var channels: std.ArrayList(ChannelInfo) = .{};
        errdefer {
            for (channels.items) |*ch| {
                self.allocator.free(ch.topic);
                self.allocator.free(ch.message_encoding);
            }
            channels.deinit(self.allocator);
        }

        var schemas: std.ArrayList(SchemaInfo) = .{};
        errdefer {
            for (schemas.items) |*sch| {
                self.allocator.free(sch.name);
                self.allocator.free(sch.encoding);
            }
            schemas.deinit(self.allocator);
        }

        var statistics: ?records.OwnedStatistics = null;

        // Create a linear reader for the summary section
        const summary_data = self.data[summary_start..summary_end];
        var reader = LinearReader.init(self.allocator, summary_data, .{
            .skip_start_magic = true,
            .skip_end_magic = true,
        });
        defer reader.deinit();

        // Read all records in summary section
        while (try reader.next()) |raw_record| {
            var record = records.parseRecord(self.allocator, raw_record.opcode, raw_record.data) catch continue;
            errdefer record.deinit(self.allocator);

            switch (record) {
                .channel => |ch| {
                    try channels.append(self.allocator, .{
                        .id = ch.id,
                        .schema_id = ch.schema_id,
                        .topic = ch.topic,
                        .message_encoding = ch.message_encoding,
                    });
                    // Don't deinit, we're taking ownership
                    record = .{ .channel = .{
                        .id = 0,
                        .schema_id = 0,
                        .topic = &.{},
                        .message_encoding = &.{},
                        .metadata = &.{},
                    } };
                },
                .schema => |sch| {
                    try schemas.append(self.allocator, .{
                        .id = sch.id,
                        .name = sch.name,
                        .encoding = sch.encoding,
                    });
                    // Don't deinit, we're taking ownership
                    record = .{ .schema = .{
                        .id = 0,
                        .name = &.{},
                        .encoding = &.{},
                        .data = &.{},
                    } };
                },
                .statistics => |stats| {
                    statistics = stats;
                    // Don't deinit, we're taking ownership
                    record = .{ .statistics = .{
                        .message_count = 0,
                        .schema_count = 0,
                        .channel_count = 0,
                        .attachment_count = 0,
                        .metadata_count = 0,
                        .chunk_count = 0,
                        .message_start_time = 0,
                        .message_end_time = 0,
                        .channel_message_counts = &.{},
                    } };
                },
                else => {},
            }
            record.deinit(self.allocator);
        }

        return Summary{
            .channels = try channels.toOwnedSlice(self.allocator),
            .schemas = try schemas.toOwnedSlice(self.allocator),
            .statistics = statistics,
            .allocator = self.allocator,
        };
    }
};

test "summary reader - empty file" {
    const allocator = std.testing.allocator;

    // Build minimal MCAP file with no summary
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    // Start magic
    try buffer.appendSlice(allocator, &records.MAGIC);

    // Footer with no summary
    try buffer.append(allocator, @intFromEnum(records.Opcode.footer));
    var len_bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &len_bytes, 20, .little);
    try buffer.appendSlice(allocator, &len_bytes);

    // Footer data: summary_start=0, summary_offset_start=0, summary_crc=0
    var footer_data: [20]u8 = undefined;
    std.mem.writeInt(u64, footer_data[0..8], 0, .little);
    std.mem.writeInt(u64, footer_data[8..16], 0, .little);
    std.mem.writeInt(u32, footer_data[16..20], 0, .little);
    try buffer.appendSlice(allocator, &footer_data);

    // End magic
    try buffer.appendSlice(allocator, &records.MAGIC);

    var reader = SummaryReader.init(allocator, buffer.items, .{});
    var summary = try reader.readSummary();
    defer summary.deinit();

    try std.testing.expectEqual(@as(usize, 0), summary.channels.len);
    try std.testing.expectEqual(@as(usize, 0), summary.schemas.len);
}
