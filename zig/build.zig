const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Build options
    const zstd_enabled = b.option(bool, "zstd", "Enable zstd compression") orelse true;
    const lz4_enabled = b.option(bool, "lz4", "Enable LZ4 compression") orelse true;

    const options = b.addOptions();
    options.addOption(bool, "zstd_enabled", zstd_enabled);
    options.addOption(bool, "lz4_enabled", lz4_enabled);

    // Main library module
    const mcap_module = b.createModule(.{
        .root_source_file = b.path("src/mcap.zig"),
        .target = target,
        .optimize = optimize,
    });
    mcap_module.addOptions("build_options", options);

    // Link system libraries for compression
    if (zstd_enabled) {
        mcap_module.link_libcpp = true;
        mcap_module.linkSystemLibrary("zstd", .{});
    }

    if (lz4_enabled) {
        mcap_module.link_libcpp = true;
        mcap_module.linkSystemLibrary("lz4", .{});
    }

    // Examples
    const examples = [_][]const u8{
        "conformance_reader",
        "conformance_writer",
        "mcapcat",
        "simple_writer",
    };
    inline for (examples) |example_name| {
        const example = b.addExecutable(.{
            .name = example_name,
            .root_module = b.createModule(.{
                .root_source_file = b.path("examples/" ++ example_name ++ ".zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        example.root_module.addImport("mcap", mcap_module);

        if (zstd_enabled) {
            example.linkSystemLibrary("zstd");
            example.linkLibC();
        }
        if (lz4_enabled) {
            example.linkSystemLibrary("lz4");
            example.linkLibC();
        }

        const install_example = b.addInstallArtifact(example, .{});
        const example_step = b.step(
            "example-" ++ example_name,
            "Build the " ++ example_name ++ " example",
        );
        example_step.dependOn(&install_example.step);
    }

    // Tests
    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/mcap.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    tests.root_module.addOptions("build_options", options);

    if (zstd_enabled) {
        tests.linkSystemLibrary("zstd");
        tests.linkLibC();
    }
    if (lz4_enabled) {
        tests.linkSystemLibrary("lz4");
        tests.linkLibC();
    }

    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run library tests");
    test_step.dependOn(&run_tests.step);

    // Individual test files
    const test_files = [_][]const u8{
        "test/records_test.zig",
        "test/reader_test.zig",
        "test/writer_test.zig",
        "test/compression_test.zig",
        "test/attachment_metadata_test.zig",
        "test/schema_error_test.zig",
        "test/chunk_determinism_test.zig",
        "test/crc_test.zig",
        "test/conformance_test.zig",
        "test/indexed_filtering_test.zig",
    };
    inline for (test_files) |test_file| {
        const file_test = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(test_file),
                .target = target,
                .optimize = optimize,
            }),
        });
        file_test.root_module.addImport("mcap", mcap_module);
        file_test.root_module.addOptions("build_options", options);

        if (zstd_enabled) {
            file_test.linkSystemLibrary("zstd");
            file_test.linkLibC();
        }
        if (lz4_enabled) {
            file_test.linkSystemLibrary("lz4");
            file_test.linkLibC();
        }

        run_tests.step.dependOn(&b.addRunArtifact(file_test).step);
    }
}
