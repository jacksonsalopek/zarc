const std = @import("std");
const types = @import("types.zig");
const utils = @import("utils.zig");

const DarcHeader = types.DarcHeader;
const DarcTableEntry = types.DarcTableEntry;

pub const DarcExtractor = struct {
    allocator: std.mem.Allocator,
    archive_file: std.fs.File,
    header: DarcHeader,
    table_buffer: []u8,
    table_entries: []DarcTableEntry,
    filename_table_offset: usize,
    total_entries: u32,
    filedata_offset: u32,

    /// Initialize a DARC extractor from an archive file
    pub fn init(allocator: std.mem.Allocator, archive_path: []const u8) !DarcExtractor {
        const file = try std.fs.cwd().openFile(archive_path, .{});
        errdefer file.close();

        // Read and validate header
        var header: DarcHeader = undefined;
        const bytes_read = try file.readAll(std.mem.asBytes(&header));
        if (bytes_read != @sizeOf(DarcHeader)) {
            return error.InvalidHeader;
        }
        try header.validate();

        // Read table data
        const table_size = header.table_size;
        const table_buffer = try allocator.alloc(u8, table_size);
        errdefer allocator.free(table_buffer);

        try file.seekTo(header.table_offset);
        const table_bytes_read = try file.readAll(table_buffer);
        if (table_bytes_read != table_size) {
            return error.InvalidTable;
        }

        // First, read the first entry to get the total entry count
        // The table consists of: [entries...][filename table...]
        if (table_buffer.len < @sizeOf(DarcTableEntry)) {
            return error.InvalidTable;
        }
        
        const first_entry: *const DarcTableEntry = @alignCast(@ptrCast(table_buffer.ptr));
        const total_entries = first_entry.size & 0xFFFFFF;
        const filename_table_offset = total_entries * @sizeOf(DarcTableEntry);

        if (table_size < filename_table_offset) {
            return error.InvalidTableSize;
        }

        if (total_entries < 2) {
            return error.InvalidEntryCount;
        }

        // Now slice the buffer to only the entries portion and convert to slice
        const entries_bytes = table_buffer[0..filename_table_offset];
        const table_entries: []DarcTableEntry = @alignCast(std.mem.bytesAsSlice(DarcTableEntry, entries_bytes));

        return DarcExtractor{
            .allocator = allocator,
            .archive_file = file,
            .header = header,
            .table_buffer = table_buffer,
            .table_entries = table_entries,
            .filename_table_offset = filename_table_offset,
            .total_entries = total_entries,
            .filedata_offset = header.filedata_offset,
        };
    }

    /// Clean up resources
    pub fn deinit(self: *DarcExtractor) void {
        self.allocator.free(self.table_buffer);
        self.archive_file.close();
    }

    /// Extract the entire archive to the output directory
    pub fn extract(self: *DarcExtractor, output_dir: []const u8) !void {
        try utils.ensureDir(output_dir);

        var base_path_buf: [std.fs.max_path_bytes]u8 = undefined;
        @memset(&base_path_buf, 0);
        base_path_buf[0] = std.fs.path.sep;

        // Start extraction from entry 2 (skip null and "." entries)
        try self.extractRange(2, self.total_entries, output_dir, &base_path_buf, 1);
    }

    /// Extract a range of entries recursively
    fn extractRange(
        self: *DarcExtractor,
        start_entry: u32,
        end_entry: u32,
        output_dir: []const u8,
        base_path_buf: *[std.fs.max_path_bytes]u8,
        base_path_len: usize,
    ) anyerror!void {
        var pos: u32 = start_entry;
        
        while (pos < end_entry) : (pos += 1) {
            const entry = &self.table_entries[pos];
            const fn_offset = entry.getFilenameOffset();
            const is_dir = entry.isDirectory();
            const offset = entry.offset;
            const size = entry.size;

            // Read and convert filename
            const filename_utf8 = try self.readFilename(fn_offset);
            defer self.allocator.free(filename_utf8);

            // Build paths using std.fs.path for efficiency
            var arc_path_buf: [std.fs.max_path_bytes]u8 = undefined;
            const arc_path = try std.fmt.bufPrint(&arc_path_buf, "{s}{s}", .{
                base_path_buf[0..base_path_len],
                filename_utf8,
            });

            var fs_path_buf: [std.fs.max_path_bytes]u8 = undefined;
            const fs_path = try std.fmt.bufPrint(&fs_path_buf, "{s}{s}", .{
                output_dir,
                arc_path,
            });

            std.debug.print("{s}\n", .{arc_path});

            if (is_dir) {
                try self.extractDirectory(
                    pos,
                    size,
                    output_dir,
                    base_path_buf,
                    base_path_len,
                    filename_utf8,
                    fs_path,
                );
                pos = size - 1; // Skip to end of directory
            } else {
                try self.extractFile(offset, size, fs_path);
            }
        }
    }

    /// Extract a directory and its contents
    fn extractDirectory(
        self: *DarcExtractor,
        pos: u32,
        size: u32,
        output_dir: []const u8,
        base_path_buf: *[std.fs.max_path_bytes]u8,
        base_path_len: usize,
        filename: []const u8,
        fs_path: []const u8,
    ) anyerror!void {
        if (size > self.total_entries) {
            return error.InvalidDirectorySize;
        }

        // Create directory
        try utils.ensureDir(fs_path);

        // Save and update base path (avoid aliasing by building manually)
        const saved_len = base_path_len;
        
        // Manually append filename and separator to avoid memcpy aliasing
        var new_len = base_path_len;
        
        // Copy filename
        if (new_len + filename.len > base_path_buf.len) {
            return error.PathTooLong;
        }
        @memcpy(base_path_buf[new_len .. new_len + filename.len], filename);
        new_len += filename.len;
        
        // Add path separator
        if (new_len >= base_path_buf.len) {
            return error.PathTooLong;
        }
        base_path_buf[new_len] = std.fs.path.sep;
        new_len += 1;

        // Recursively extract directory contents
        try self.extractRange(pos + 1, size, output_dir, base_path_buf, new_len);

        // Restore base path
        @memset(base_path_buf[saved_len..], 0);
    }

    /// Extract a single file
    fn extractFile(self: *DarcExtractor, offset: u32, size: u32, output_path: []const u8) !void {
        // Validate offset and size
        const file_stat = try self.archive_file.stat();
        if (offset >= file_stat.size or size > file_stat.size or offset + size > file_stat.size) {
            return error.InvalidFileOffsetOrSize;
        }

        // Read file data
        const file_data = try self.allocator.alloc(u8, size);
        defer self.allocator.free(file_data);

        try self.archive_file.seekTo(offset);
        const bytes_read = try self.archive_file.readAll(file_data);
        if (bytes_read != size) {
            return error.IncompleteRead;
        }

        // Write to output file
        try utils.writeFile(output_path, file_data);
    }

    /// Read and convert a UTF-16LE filename to UTF-8
    fn readFilename(self: *DarcExtractor, offset: u24) ![]u8 {
        const abs_offset = self.filename_table_offset + offset;
        
        if (abs_offset >= self.table_buffer.len) {
            return error.InvalidFilenameOffset;
        }

        return try utils.utf16LeToUtf8Alloc(
            self.allocator,
            self.table_buffer[abs_offset..],
        );
    }

};

