const std = @import("std");
const types = @import("types.zig");
const utils = @import("utils.zig");

const DarcHeader = types.DarcHeader;
const DarcTableEntry = types.DarcTableEntry;
const BuildTableEntry = types.BuildTableEntry;

pub const DarcBuilder = struct {
    allocator: std.mem.Allocator,
    output_file: std.fs.File,
    total_entries: u32,
    table_size: u32,
    filedata_offset: u32,
    filedata_size: u32,
    filename_table_size: u32,

    /// Initialize a DARC builder for creating an archive
    pub fn init(allocator: std.mem.Allocator, output_path: []const u8) !DarcBuilder {
        const file = try std.fs.cwd().createFile(output_path, .{ .truncate = true });
        return DarcBuilder{
            .allocator = allocator,
            .output_file = file,
            .total_entries = 0,
            .table_size = 0,
            .filedata_offset = 0,
            .filedata_size = 0,
            .filename_table_size = 0,
        };
    }

    /// Clean up resources
    pub fn deinit(self: *DarcBuilder) void {
        self.output_file.close();
    }

    /// Build a DARC archive from the input directory
    pub fn build(self: *DarcBuilder, input_dir: []const u8) !void {
        // Build the entry table structure
        var root_entry = try self.buildTableStructure(input_dir);
        defer root_entry.deinit();
        defer self.allocator.destroy(root_entry);

        // Calculate final sizes
        self.filedata_offset = 0x1c + self.table_size;

        // Write archive components
        try self.writeHeader();
        try self.writeInitialEntries();
        try self.writeTableEntries(root_entry, .entries);
        try self.writeInitialFilenames();
        try self.writeTableEntries(root_entry, .filenames);
        try self.padToFiledata();
        try self.writeTableEntries(root_entry, .filedata);
    }

    /// Build the table structure by scanning the filesystem
    fn buildTableStructure(self: *DarcBuilder, dir_path: []const u8) !*BuildTableEntry {
        std.debug.print("Building archive filesystem...\n", .{});

        // Initialize counters for null and "." entries
        self.total_entries = 2;
        self.filename_table_size = 2 * @sizeOf(u16) + @sizeOf(u16); // null + "." + null terminator

        const root = try BuildTableEntry.create(self.allocator);
        try self.scanDirectory(root, dir_path, "");

        self.table_size = self.total_entries * @sizeOf(DarcTableEntry) + self.filename_table_size;

        return root;
    }

    /// Recursively scan a directory and build the table
    fn scanDirectory(
        self: *DarcBuilder,
        parent: *BuildTableEntry,
        base_path: []const u8,
        rel_path: []const u8,
    ) anyerror!void {
        // Use std.fs.path.join for path building
        const full_path = if (rel_path.len > 0)
            try std.fs.path.join(self.allocator, &[_][]const u8{ base_path, rel_path })
        else
            try self.allocator.dupe(u8, base_path);
        defer self.allocator.free(full_path);

        var dir = try std.fs.cwd().openDir(full_path, .{ .iterate = true });
        defer dir.close();

        var iter = dir.iterate();
        var current: ?*BuildTableEntry = null;
        var child_count: u32 = 0;

        while (try iter.next()) |dir_entry| {
            // Skip . and ..
            if (std.mem.eql(u8, dir_entry.name, ".") or std.mem.eql(u8, dir_entry.name, "..")) {
                continue;
            }

            const new_entry = try self.createBuildEntry(
                parent,
                dir_entry,
                base_path,
                rel_path,
            );

            // Link entry into list
            if (current) |curr| {
                curr.next = new_entry;
            } else {
                parent.child = new_entry;
            }
            current = new_entry;

            child_count += 1;
        }

        parent.total_children = child_count;
    }

    /// Create a build entry for a filesystem item
    fn createBuildEntry(
        self: *DarcBuilder,
        parent: *BuildTableEntry,
        dir_entry: std.fs.Dir.Entry,
        base_path: []const u8,
        rel_path: []const u8,
    ) !*BuildTableEntry {
        const new_entry = try BuildTableEntry.create(self.allocator);
        errdefer self.allocator.destroy(new_entry);

        new_entry.entry_index = self.total_entries;
        new_entry.parent = parent;
        new_entry.fs_path = try self.allocator.dupe(u8, dir_entry.name);

        // Convert filename to UTF-16LE
        const utf16_name = try utils.utf8ToUtf16LeAlloc(self.allocator, dir_entry.name);
        new_entry.arc_name = utf16_name;

        // Set filename offset in table
        new_entry.entry.setFilenameOffset(
            @intCast(self.filename_table_size),
            dir_entry.kind == .directory,
        );
        self.filename_table_size += @intCast((utf16_name.len + 1) * @sizeOf(u16));

            // Build archive path for display
            const arc_path = try self.buildArcPath(rel_path, dir_entry.name);
            defer if (rel_path.len > 0) self.allocator.free(arc_path);
            std.debug.print("{s}\n", .{arc_path});

        self.total_entries += 1;

        if (dir_entry.kind == .directory) {
            try self.scanDirectory(new_entry, base_path, arc_path);
            new_entry.entry.size = self.total_entries;
        } else {
            try self.processFile(new_entry, base_path, arc_path);
        }

        return new_entry;
    }

    /// Process a file entry (set size and offset)
    fn processFile(
        self: *DarcBuilder,
        entry: *BuildTableEntry,
        base_path: []const u8,
        arc_path: []const u8,
    ) !void {
        // Use std.fs.path.join for cleaner path handling
        const file_path = try std.fs.path.join(self.allocator, &[_][]const u8{ base_path, arc_path });
        defer self.allocator.free(file_path);
        
        const file = try std.fs.cwd().openFile(file_path, .{});
        defer file.close();

        const stat = try file.stat();
        entry.entry.size = @intCast(stat.size);
        entry.entry.offset = self.filedata_offset + self.filedata_size;
        self.filedata_size += @intCast(stat.size);
    }

    /// Write the DARC header
    fn writeHeader(self: *DarcBuilder) !void {
        var header = DarcHeader.init();
        header.filesize = self.filedata_offset + self.filedata_size;
        header.table_size = self.table_size;
        header.filedata_offset = self.filedata_offset;

        try self.output_file.writeAll(std.mem.asBytes(&header));
    }

    /// Write the initial null and "." entries
    fn writeInitialEntries(self: *DarcBuilder) !void {
        const initial_entries = [2]DarcTableEntry{
            DarcTableEntry.init(0x0, true, 0, self.total_entries),
            DarcTableEntry.init(0x2, true, 0, self.total_entries),
        };
        try self.output_file.writeAll(std.mem.sliceAsBytes(&initial_entries));
    }

    /// Write the initial filename table entries (null and ".")
    fn writeInitialFilenames(self: *DarcBuilder) !void {
        const null_and_dot = [_]u16{ 0, '.', 0 };
        try self.output_file.writeAll(std.mem.sliceAsBytes(&null_and_dot));
    }

    /// Pad with zeros to reach filedata offset
    fn padToFiledata(self: *DarcBuilder) !void {
        const zero: u8 = 0;
        while ((try self.output_file.getPos()) < self.filedata_offset) {
            try self.output_file.writeAll(&[_]u8{zero});
        }
    }

    const WriteMode = enum { entries, filenames, filedata };

    /// Write table entries in specified mode
    fn writeTableEntries(self: *DarcBuilder, entry: *BuildTableEntry, mode: WriteMode) !void {
        if (entry.child) |child| {
            try self.writeEntriesRecursive(child, mode);
        }
    }

    /// Recursively write entries
    fn writeEntriesRecursive(self: *DarcBuilder, entry: *BuildTableEntry, mode: WriteMode) !void {
        switch (mode) {
            .entries => {
                try self.output_file.writeAll(std.mem.asBytes(&entry.entry));
            },
            .filenames => {
                try self.output_file.writeAll(std.mem.sliceAsBytes(entry.arc_name));
                const zero: u16 = 0;
                try self.output_file.writeAll(std.mem.asBytes(&zero));
            },
            .filedata => {
                if (!entry.entry.isDirectory()) {
                    try self.writeFileData(entry);
                }
            },
        }

        // Process children and siblings
        if (entry.child) |child| {
            try self.writeEntriesRecursive(child, mode);
        }
        if (entry.next) |next| {
            try self.writeEntriesRecursive(next, mode);
        }
    }

    /// Write the data for a file entry
    fn writeFileData(self: *DarcBuilder, entry: *BuildTableEntry) !void {
        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        const file_path = try self.buildEntryPath(entry, &path_buf);
        defer self.allocator.free(file_path);

        // Use std lib's efficient readToEndAlloc via our utility
        const file_data = try utils.readFileAlloc(self.allocator, file_path);
        defer self.allocator.free(file_data);

        try self.output_file.writeAll(file_data);
    }

    /// Build archive path for display using std.fs.path
    fn buildArcPath(self: *DarcBuilder, rel_path: []const u8, name: []const u8) ![]const u8 {
        if (rel_path.len > 0) {
            return try std.fs.path.join(self.allocator, &[_][]const u8{ rel_path, name });
        } else {
            return try self.allocator.dupe(u8, name);
        }
    }

    /// Build full filesystem path for an entry by traversing parent chain
    fn buildEntryPath(self: *DarcBuilder, entry: *BuildTableEntry, buf: *[std.fs.max_path_bytes]u8) ![]const u8 {
        _ = buf;
        var parts: std.ArrayList([]const u8) = .empty;
        defer parts.deinit(self.allocator);

        var current: ?*BuildTableEntry = entry;
        while (current) |curr| {
            if (curr.fs_path.len > 0) {
                try parts.insert(self.allocator, 0, curr.fs_path);
            }
            current = curr.parent;
        }

        // Use std.fs.path.join for proper path construction
        return try std.fs.path.join(self.allocator, parts.items);
    }
};

