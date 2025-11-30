const std = @import("std");

/// Convert UTF-16LE bytes to UTF-8 string
pub fn utf16LeToUtf8Alloc(allocator: std.mem.Allocator, utf16_bytes: []const u8) ![]u8 {
    const utf16_data: []const u16 = @alignCast(std.mem.bytesAsSlice(u16, utf16_bytes));
    
    // Use std.mem.indexOfScalar for finding null terminator (more efficient)
    const len = std.mem.indexOfScalar(u16, utf16_data, 0) orelse utf16_data.len;
    
    return try std.unicode.utf16LeToUtf8Alloc(allocator, utf16_data[0..len]);
}

/// Convert UTF-8 string to UTF-16LE
pub fn utf8ToUtf16LeAlloc(allocator: std.mem.Allocator, utf8_str: []const u8) ![]u16 {
    return try std.unicode.utf8ToUtf16LeAlloc(allocator, utf8_str);
}

/// Ensure a directory exists, creating it if necessary
pub fn ensureDir(path: []const u8) !void {
    std.fs.cwd().makePath(path) catch |err| {
        if (err != error.PathAlreadyExists) return err;
    };
}

/// Join path components using standard library (allocates memory)
pub fn joinPath(allocator: std.mem.Allocator, parts: []const []const u8) ![]const u8 {
    return try std.fs.path.join(allocator, parts);
}

/// Read entire file using std.fs.File.readToEndAlloc (more efficient)
pub fn readFileAlloc(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();
    
    // Use standard library's optimized readToEndAlloc
    const max_size = std.math.maxInt(usize);
    return try file.readToEndAlloc(allocator, max_size);
}

/// Write buffer to file
pub fn writeFile(path: []const u8, data: []const u8) !void {
    const file = try std.fs.cwd().createFile(path, .{});
    defer file.close();
    try file.writeAll(data);
}

test "utf16LeToUtf8Alloc with null terminator" {
    const allocator = std.testing.allocator;
    
    // "test" in UTF-16LE with null terminator
    const utf16_bytes = [_]u8{ 't', 0, 'e', 0, 's', 0, 't', 0, 0, 0 };
    const result = try utf16LeToUtf8Alloc(allocator, &utf16_bytes);
    defer allocator.free(result);
    
    try std.testing.expectEqualStrings("test", result);
}

test "joinPath combines path components" {
    const allocator = std.testing.allocator;
    
    const result = try joinPath(allocator, &[_][]const u8{ "foo", "bar", "baz" });
    defer allocator.free(result);
    
    // Verify all components are present
    try std.testing.expect(std.mem.indexOf(u8, result, "foo") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "bar") != null);
    try std.testing.expect(std.mem.indexOf(u8, result, "baz") != null);
}

