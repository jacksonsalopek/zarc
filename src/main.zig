const std = @import("std");
const zarc = @import("zarc");

const DarcExtractor = zarc.DarcExtractor;
const DarcBuilder = zarc.DarcBuilder;

const ProcessingMode = enum {
    extract,
    build,

    pub fn fromString(mode: []const u8) ?ProcessingMode {
        if (std.mem.eql(u8, mode, "--extract")) {
            return .extract;
        } else if (std.mem.eql(u8, mode, "--build")) {
            return .build;
        }
        return null;
    }
};

fn printUsage(program_name: []const u8) void {
    std.debug.print("DARC Archive Tool - Extract and build 3DS DARC archives\n\n", .{});
    std.debug.print("Usage:\n", .{});
    std.debug.print("  Extract: {s} --extract <archive.arc> <output_directory>\n", .{program_name});
    std.debug.print("  Build:   {s} --build <output.arc> <input_directory>\n\n", .{program_name});
    std.debug.print("Examples:\n", .{});
    std.debug.print("  {s} --extract game.arc extracted/\n", .{program_name});
    std.debug.print("  {s} --build modified.arc source_files/\n", .{program_name});
}

fn handleExtract(allocator: std.mem.Allocator, archive_path: []const u8, output_dir: []const u8) !void {
    var extractor = try DarcExtractor.init(allocator, archive_path);
    defer extractor.deinit();

    std.debug.print("Total table entries: 0x{x}.\n", .{extractor.total_entries});
    try extractor.extract(output_dir);
    std.debug.print("Extraction completed successfully.\n", .{});
}

fn handleBuild(allocator: std.mem.Allocator, output_path: []const u8, input_dir: []const u8) !void {
    var builder = try DarcBuilder.init(allocator, output_path);
    defer builder.deinit();

    std.debug.print("Writing the actual archive to the file...\n", .{});
    try builder.build(input_dir);
    std.debug.print("Archive created successfully.\n", .{});
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    if (args.len != 4) {
        printUsage(args[0]);
        return error.InvalidArguments;
    }

    const mode = ProcessingMode.fromString(args[1]) orelse {
        std.debug.print("Error: Invalid mode '{s}'\n\n", .{args[1]});
        printUsage(args[0]);
        return error.InvalidMode;
    };

    const archive_path = args[2];
    const directory_path = args[3];

    switch (mode) {
        .extract => try handleExtract(allocator, archive_path, directory_path),
        .build => try handleBuild(allocator, archive_path, directory_path),
    }
}
