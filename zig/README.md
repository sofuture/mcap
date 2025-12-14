# MCAP for Zig

A Zig library for reading and writing [MCAP](https://mcap.dev) files.

## Features

- ✅ **Read MCAP files** - Linear and indexed reading with automatic chunk decompression
- ✅ **Write MCAP files** - Support for chunking, compression, and indexed writing
- ✅ **Compression** - Zstd and LZ4 support via FFI bindings
- ✅ **Sans-I/O architecture** - Flexible readers that work with any I/O primitive
- ✅ **Type-safe** - Idiomatic Zig with strong typing and error handling
- ✅ **Memory efficient** - Zero-copy reading where possible, explicit allocator threading
- ✅ **Spec compliant** - Follows the [MCAP specification](https://mcap.dev/spec)

## Installation

Add this to your `build.zig.zon`:

```zig
.dependencies = .{
    .mcap = .{
        .url = "https://github.com/foxglove/mcap/archive/zig-v0.1.0.tar.gz",
        .hash = "...",
    },
},
```

### System Dependencies

The library requires system libraries for compression:

```bash
# Ubuntu/Debian
sudo apt install libzstd-dev liblz4-dev

# macOS
brew install zstd lz4

# Fedora
sudo dnf install zstd-devel lz4-devel
```

## Quick Start

### Reading an MCAP file

```zig
const std = @import("std");
const mcap = @import("mcap");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Read file into memory (or use memory mapping)
    const file = try std.fs.cwd().openFile("data.mcap", .{});
    defer file.close();
    const data = try file.readToEndAlloc(allocator, 1024 * 1024 * 1024);
    defer allocator.free(data);

    // Create message stream
    var stream = try mcap.MessageStream.init(allocator, data);
    defer stream.deinit();

    // Iterate over messages
    while (try stream.next()) |msg| {
        std.debug.print("Channel: {s}, Time: {}, Data: {} bytes\n", .{
            msg.channel.topic,
            msg.log_time,
            msg.data.len,
        });
    }
}
```

### Writing an MCAP file

```zig
const std = @import("std");
const mcap = @import("mcap");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    // Create output file
    const file = try std.fs.cwd().createFile("output.mcap", .{});
    defer file.close();

    // Initialize writer
    var writer = try mcap.Writer.init(allocator, file, .{
        .profile = "my_app",
        .compression = .zstd,
        .use_chunks = true,
    });
    defer writer.deinit();

    // Add schema
    const schema_id = try writer.addSchema(
        "example.Pose",
        "json",
        \\{"type":"object","properties":{"x":{"type":"number"}}}
    );

    // Add channel
    const channel_id = try writer.addChannel(
        schema_id,
        "/robot/pose",
        "json",
    );

    // Write messages
    var i: u32 = 0;
    while (i < 100) : (i += 1) {
        const timestamp = i * 1000000; // nanoseconds
        try writer.writeMessage(
            channel_id,
            i,
            timestamp,
            timestamp,
            "{\"x\":1.5}",
        );
    }

    // Finalize
    try writer.finish();
}
```

## API Overview

### High-Level API

- **`MessageStream`** - Iterator over messages with linked channel/schema info
- **`Writer`** - High-level MCAP file writer with automatic chunking
- **`readSummary()`** - Extract metadata from MCAP file summary

### Sans-I/O API

For more control or async I/O integration:

- **`LinearReader`** - Sequential record reader
- **`SummaryReader`** - Read file metadata from summary section
- **`IndexedReader`** - Random access reading using indexes

### Record Types

All MCAP record types are supported:
- Header, Footer
- Schema, Channel, Message
- Chunk, MessageIndex, ChunkIndex
- Attachment, AttachmentIndex
- Statistics, Metadata, MetadataIndex
- SummaryOffset, DataEnd

## Configuration Options

### Writer Options

```zig
const options = mcap.WriteOptions{
    .profile = "ros2",              // Profile name
    .library = "my-app-v1.0",       // Library identifier
    .compression = .zstd,           // Compression: .none, .zstd, .lz4
    .compression_level = 3,         // Compression level (algorithm-specific)
    .chunk_size = 768 * 1024,       // Target chunk size in bytes
    .use_chunks = true,             // Enable chunking
    .calculate_crcs = true,         // Calculate CRC checksums
};
```

### Reader Options

```zig
const options = mcap.LinearReaderOptions{
    .skip_start_magic = false,
    .skip_end_magic = false,
    .emit_chunks = false,               // Emit chunk records vs decompress
    .validate_chunk_crcs = true,
    .validate_data_section_crc = false,
};
```

## Building

```bash
# Build library
zig build

# Run tests
zig build test

# Build examples
zig build example-simple_writer
zig build example-mcapcat
zig build example-conformance_reader
zig build example-conformance_writer
```

### Build Options

```bash
# Disable compression support
zig build -Dzstd=false -Dlz4=false

# Build with specific optimization
zig build -Doptimize=ReleaseFast
```

## Examples

See the `examples/` directory for complete examples:

- **`simple_writer.zig`** - Basic MCAP file creation
- **`mcapcat.zig`** - Read and display MCAP file contents
- **`conformance_reader.zig`** - Conformance test reader
- **`conformance_writer.zig`** - Conformance test writer

## Architecture

This library closely follows the Rust MCAP implementation structure:

```
zig/
├── src/
│   ├── mcap.zig              # Main module exports
│   ├── records.zig           # MCAP record types & parsing
│   ├── read.zig              # High-level read API
│   ├── write.zig             # High-level write API
│   ├── chunk_sink.zig        # Chunk buffering
│   ├── crc32.zig             # CRC32 implementation
│   ├── compression/
│   │   ├── compression.zig   # Compression interface
│   │   ├── zstd.zig         # Zstd FFI bindings
│   │   └── lz4.zig          # LZ4 FFI bindings
│   └── sans_io/
│       ├── linear_reader.zig     # Sequential reader
│       ├── indexed_reader.zig    # Indexed reader
│       ├── summary_reader.zig    # Summary reader
│       └── decompressor.zig      # Decompression utilities
├── test/                     # Unit tests
└── examples/                 # Example programs
```

### Design Principles

1. **Explicit allocators** - All allocations use passed `Allocator`, no hidden allocations
2. **Error unions** - Zig's `!T` error handling throughout
3. **Zero-copy where possible** - Return slices into source data when feasible
4. **Comptime configuration** - Compression support via build options
5. **Clear ownership** - Explicit `.deinit()` for cleanup

## Comparison with Rust Implementation

| Feature | Rust | Zig |
|---------|------|-----|
| Binary parsing | `binrw` crate | Manual with `std.mem.readInt` |
| Memory management | `Cow<'a, [u8]>` | Explicit allocators + slices |
| Compression | Feature flags | Comptime build options |
| Error handling | `Result<T, E>` | Error unions `!T` |
| Iterators | `Iterator` trait | Struct with `next()` method |

## Performance

The Zig implementation aims for performance within 2x of the Rust implementation. Benchmarks TBD.

## Testing

The library includes:
- **Unit tests** - Embedded in each module
- **Integration tests** - In `test/` directory
- **Conformance tests** - Compatible with MCAP test suite

Run all tests:
```bash
zig build test
```

## Contributing

This library is part of the MCAP project. See the main [MCAP repository](https://github.com/foxglove/mcap) for contribution guidelines.

## License

Apache-2.0 - See [LICENSE](LICENSE) file.

## Resources

- [MCAP Specification](https://mcap.dev/spec)
- [MCAP Website](https://mcap.dev)
- [Rust Implementation](https://github.com/foxglove/mcap/tree/main/rust)
- [Zig Documentation](https://ziglang.org/documentation/)

## Status

This is a new implementation. Current status:

- ✅ Core record parsing
- ✅ Linear reading with chunk decompression
- ✅ Basic writing with chunking
- ✅ Zstd/LZ4 compression via FFI
- ⚠️ Summary and indexed reading (basic implementation)
- ⚠️ Conformance tests (in progress)
- ❌ Async I/O support (planned)
- ❌ Attachment streaming (planned)

## Version

Current version: 0.1.0 (Alpha)

## Support

For questions or issues specific to the Zig implementation, please file an issue in the main MCAP repository with the `zig` label.
