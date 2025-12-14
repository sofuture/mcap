// Sans-I/O linear reader
// Based on rust/src/sans_io/linear_reader.rs
// Reads MCAP files sequentially, handling chunk decompression transparently

const std = @import("std");
const Allocator = std.mem.Allocator;
const records = @import("../records.zig");
const crc32_module = @import("../crc32.zig");
const decompressor = @import("decompressor.zig");

pub const LinearReaderError = error{
    BadMagic,
    UnexpectedEof,
    InvalidRecord,
    RecordTooShort,
    BadChunkCrc,
    BadDataCrc,
    OutOfMemory,
    UnexpectedChunkRecord,
    InvalidUtf8,
    Overflow,
    UnsupportedCompression,
    DecompressionFailed,
    InvalidCompression,
    CompressionFailed,
};

/// Options for configuring the linear reader
pub const LinearReaderOptions = struct {
    /// Skip validating start magic bytes
    skip_start_magic: bool = false,
    /// Skip validating end magic bytes
    skip_end_magic: bool = false,
    /// Emit chunk records instead of decompressing them
    emit_chunks: bool = false,
    /// Validate chunk CRCs
    validate_chunk_crcs: bool = false,
    /// Validate data section CRC
    validate_data_section_crc: bool = false,
};

/// State of the linear reader
const ReaderState = enum {
    start_magic,
    reading_records,
    in_chunk,
    end_magic,
    finished,
};

/// Represents a raw record with opcode and data
pub const RawRecord = struct {
    opcode: u8,
    data: []const u8,
};

/// Linear reader for MCAP files
/// Reads records sequentially from start to end
pub const LinearReader = struct {
    allocator: Allocator,
    data: []const u8,
    position: usize,
    state: ReaderState,
    options: LinearReaderOptions,
    data_section_crc: ?crc32_module.Crc32,

    // Chunk state
    chunk_data: ?[]u8, // Decompressed chunk data
    chunk_pos: usize,

    pub fn init(allocator: Allocator, data: []const u8, options: LinearReaderOptions) LinearReader {
        return .{
            .allocator = allocator,
            .data = data,
            .position = 0,
            .state = if (options.skip_start_magic) .reading_records else .start_magic,
            .options = options,
            .data_section_crc = if (options.validate_data_section_crc) crc32_module.Crc32{} else null,
            .chunk_data = null,
            .chunk_pos = 0,
        };
    }

    pub fn deinit(self: *LinearReader) void {
        if (self.chunk_data) |data| {
            self.allocator.free(data);
            self.chunk_data = null;
        }
    }

    /// Read the next record from the file
    pub fn next(self: *LinearReader) LinearReaderError!?RawRecord {
        while (true) {
            switch (self.state) {
                .start_magic => {
                    if (!try self.checkMagic()) {
                        return error.BadMagic;
                    }
                    self.state = .reading_records;
                },
                .reading_records => {
                    if (self.position >= self.data.len) {
                        if (self.options.skip_end_magic) {
                            self.state = .finished;
                            return null;
                        } else {
                            self.state = .end_magic;
                            continue;
                        }
                    }

                    return try self.readRecord();
                },
                .in_chunk => {
                    // Reading from decompressed chunk data
                    if (try self.readChunkRecord()) |record| {
                        return record;
                    }
                    // Chunk exhausted, return to reading file records
                    if (self.chunk_data) |data| {
                        self.allocator.free(data);
                        self.chunk_data = null;
                    }
                    self.state = .reading_records;
                },
                .end_magic => {
                    if (!try self.checkMagic()) {
                        return error.BadMagic;
                    }
                    self.state = .finished;
                    return null;
                },
                .finished => return null,
            }
        }
    }

    fn checkMagic(self: *LinearReader) !bool {
        if (self.position + records.MAGIC.len > self.data.len) {
            return error.UnexpectedEof;
        }
        const magic = self.data[self.position .. self.position + records.MAGIC.len];
        const valid = std.mem.eql(u8, magic, &records.MAGIC);
        if (valid) {
            self.position += records.MAGIC.len;
        }
        return valid;
    }

    fn readRecord(self: *LinearReader) LinearReaderError!?RawRecord {
        // Check if we've reached the end (before end magic)
        const remaining = self.data.len - self.position;

        // If we have exactly 8 bytes left, it might be end magic
        if (remaining == 8 and !self.options.skip_end_magic) {
            return null; // Let checkMagic handle it in end_magic state
        }

        // Need at least 9 bytes for opcode + length
        if (self.position + 9 > self.data.len) {
            return null; // End of file
        }

        const opcode = self.data[self.position];
        self.position += 1;

        const length = std.mem.readInt(u64, self.data[self.position..][0..8], .little);
        self.position += 8;

        // Read record data
        if (self.position + length > self.data.len) {
            return error.UnexpectedEof;
        }

        const record_data = self.data[self.position .. self.position + length];

        // Update data section CRC if validating
        if (self.data_section_crc) |*crc| {
            // CRC includes opcode, length, and data
            crc.update(&[_]u8{opcode});
            var len_bytes: [8]u8 = undefined;
            std.mem.writeInt(u64, &len_bytes, length, .little);
            crc.update(&len_bytes);
            crc.update(record_data);
        }

        self.position += length;

        // Handle chunk decompression
        if (opcode == @intFromEnum(records.Opcode.chunk) and !self.options.emit_chunks) {
            try self.decompressChunk(record_data);
            self.state = .in_chunk;
            return try self.next(); // Start reading from chunk
        }

        return RawRecord{
            .opcode = opcode,
            .data = record_data,
        };
    }

    fn decompressChunk(self: *LinearReader, chunk_data: []const u8) !void {
        // Parse chunk header to get compression info
        var record = try records.parseRecord(self.allocator, @intFromEnum(records.Opcode.chunk), chunk_data);
        defer record.deinit(self.allocator);

        const chunk = record.chunk;

        // Decompress the chunk data
        const decompressed = try decompressor.decompress(
            self.allocator,
            chunk.compression,
            chunk.compressed_data,
            chunk.uncompressed_size,
        );

        // Validate CRC if requested
        if (self.options.validate_chunk_crcs) {
            const computed_crc = crc32_module.hash(decompressed);
            if (computed_crc != chunk.uncompressed_crc) {
                self.allocator.free(decompressed);
                return error.BadChunkCrc;
            }
        }

        self.chunk_data = decompressed;
        self.chunk_pos = 0;
    }

    fn readChunkRecord(self: *LinearReader) !?RawRecord {
        const chunk_data = self.chunk_data orelse return null;

        if (self.chunk_pos >= chunk_data.len) {
            return null;
        }

        // Read opcode + length from chunk
        if (self.chunk_pos + 9 > chunk_data.len) {
            return error.UnexpectedEof;
        }

        const opcode = chunk_data[self.chunk_pos];
        self.chunk_pos += 1;

        const length = std.mem.readInt(u64, chunk_data[self.chunk_pos..][0..8], .little);
        self.chunk_pos += 8;

        if (self.chunk_pos + length > chunk_data.len) {
            return error.UnexpectedEof;
        }

        const record_data = chunk_data[self.chunk_pos .. self.chunk_pos + length];
        self.chunk_pos += length;

        // Chunks should only contain certain record types
        const allowed = opcode == @intFromEnum(records.Opcode.schema) or
            opcode == @intFromEnum(records.Opcode.channel) or
            opcode == @intFromEnum(records.Opcode.message);

        if (!allowed) {
            return error.UnexpectedChunkRecord;
        }

        return RawRecord{
            .opcode = opcode,
            .data = record_data,
        };
    }
};

test "linear reader - basic" {
    const allocator = std.testing.allocator;

    // Build a minimal MCAP file
    var buffer: std.ArrayList(u8) = .{};
    defer buffer.deinit(allocator);

    // Start magic
    try buffer.appendSlice(allocator, &records.MAGIC);

    // Header record
    try buffer.append(allocator, @intFromEnum(records.Opcode.header));
    const header_data = [_]u8{
        4, 0, 0, 0, 't', 'e', 's', 't', // profile
        3, 0, 0, 0, 'z', 'i', 'g', // library
    };
    var len_bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &len_bytes, header_data.len, .little);
    try buffer.appendSlice(allocator, &len_bytes);
    try buffer.appendSlice(allocator, &header_data);

    // End magic
    try buffer.appendSlice(allocator, &records.MAGIC);

    // Create reader
    var reader = LinearReader.init(allocator, buffer.items, .{});
    defer reader.deinit();

    // Read header
    const record = (try reader.next()).?;
    try std.testing.expectEqual(@intFromEnum(records.Opcode.header), record.opcode);

    // Should be done
    try std.testing.expectEqual(@as(?RawRecord, null), try reader.next());
}
