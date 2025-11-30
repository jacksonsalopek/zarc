const std = @import("std");

/// DARC archive header structure (0x1c bytes)
pub const DarcHeader = extern struct {
    magic: [4]u8, // "darc" (0x63726164)
    bom: u16, // 0xfeff (little-endian byte order mark)
    header_len: u16, // 0x1c
    version: u32, // 0x01000000
    filesize: u32,
    table_offset: u32,
    table_size: u32,
    filedata_offset: u32,

    pub const MAGIC = "darc";
    pub const EXPECTED_BOM: u16 = 0xfeff;
    pub const EXPECTED_HEADER_LEN: u16 = 0x1c;
    pub const EXPECTED_VERSION: u32 = 0x01000000;

    /// Validate header fields
    pub fn validate(self: *const DarcHeader) !void {
        if (!std.mem.eql(u8, &self.magic, MAGIC)) {
            return error.InvalidMagic;
        }
        if (self.bom != EXPECTED_BOM) {
            return error.InvalidBOM;
        }
        if (self.header_len != EXPECTED_HEADER_LEN) {
            return error.InvalidHeaderLength;
        }
        if (self.version != EXPECTED_VERSION) {
            return error.InvalidVersion;
        }
    }

    /// Create a new header with default values
    pub fn init() DarcHeader {
        return .{
            .magic = MAGIC.*,
            .bom = EXPECTED_BOM,
            .header_len = EXPECTED_HEADER_LEN,
            .version = EXPECTED_VERSION,
            .filesize = 0,
            .table_offset = EXPECTED_HEADER_LEN,
            .table_size = 0,
            .filedata_offset = 0,
        };
    }
};

/// DARC table entry structure (12 bytes)
pub const DarcTableEntry = extern struct {
    /// Lower 24 bits = filename offset in filename table
    /// Bit 24 (0x01000000) = directory flag
    filename_offset: u32,
    /// Offset to file data (for files) or unused (for directories)
    offset: u32,
    /// File size (for files) or end entry index (for directories)
    size: u32,

    const FILENAME_OFFSET_MASK: u32 = 0x00FFFFFF;
    const DIRECTORY_FLAG: u32 = 0x01000000;

    /// Get the filename offset (lower 24 bits)
    pub fn getFilenameOffset(self: *const DarcTableEntry) u24 {
        return @truncate(self.filename_offset & FILENAME_OFFSET_MASK);
    }

    /// Check if this entry represents a directory
    pub fn isDirectory(self: *const DarcTableEntry) bool {
        return (self.filename_offset & DIRECTORY_FLAG) != 0;
    }

    /// Set the filename offset and directory flag
    pub fn setFilenameOffset(self: *DarcTableEntry, offset: u24, is_dir: bool) void {
        self.filename_offset = @as(u32, offset);
        if (is_dir) {
            self.filename_offset |= DIRECTORY_FLAG;
        }
    }

    /// Create a new entry
    pub fn init(filename_offset: u24, is_dir: bool, offset: u32, size: u32) DarcTableEntry {
        var entry = DarcTableEntry{
            .filename_offset = 0,
            .offset = offset,
            .size = size,
        };
        entry.setFilenameOffset(filename_offset, is_dir);
        return entry;
    }
};

/// Build table entry for creating archives
pub const BuildTableEntry = struct {
    entry: DarcTableEntry,
    entry_index: u32,
    total_children: u32,
    fs_path: []const u8,
    arc_name: []const u16,
    next: ?*BuildTableEntry,
    child: ?*BuildTableEntry,
    parent: ?*BuildTableEntry,
    allocator: std.mem.Allocator,

    pub fn create(allocator: std.mem.Allocator) !*BuildTableEntry {
        const entry = try allocator.create(BuildTableEntry);
        entry.* = .{
            .entry = undefined,
            .entry_index = 0,
            .total_children = 0,
            .fs_path = &.{},
            .arc_name = &.{},
            .next = null,
            .child = null,
            .parent = null,
            .allocator = allocator,
        };
        return entry;
    }

    pub fn deinit(self: *BuildTableEntry) void {
        if (self.fs_path.len > 0) {
            self.allocator.free(self.fs_path);
        }
        if (self.arc_name.len > 0) {
            self.allocator.free(self.arc_name);
        }
        if (self.next) |next| {
            next.deinit();
            self.allocator.destroy(next);
        }
        if (self.child) |child| {
            child.deinit();
            self.allocator.destroy(child);
        }
    }
};

test "DarcHeader size" {
    try std.testing.expectEqual(@sizeOf(DarcHeader), 0x1c);
}

test "DarcTableEntry size" {
    try std.testing.expectEqual(@sizeOf(DarcTableEntry), 12);
}

test "DarcTableEntry directory flag" {
    var entry = DarcTableEntry.init(0x100, true, 0, 0);
    try std.testing.expect(entry.isDirectory());
    try std.testing.expectEqual(@as(u24, 0x100), entry.getFilenameOffset());

    entry = DarcTableEntry.init(0x200, false, 0x1000, 0x500);
    try std.testing.expect(!entry.isDirectory());
    try std.testing.expectEqual(@as(u24, 0x200), entry.getFilenameOffset());
}

