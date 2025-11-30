# Standard Library Optimizations

This document details how we leverage Zig's standard library efficiently in the zarc implementation.

## Overview

Instead of reinventing the wheel, we use Zig's battle-tested standard library functions wherever possible. This results in more maintainable, performant, and correct code.

## Specific Optimizations

### 1. **String Search: `std.mem.indexOfScalar`**

**Before (Manual Loop):**
```zig
var len: usize = 0;
while (len < utf16_data.len and utf16_data[len] != 0) : (len += 1) {}
```

**After (Standard Library):**
```zig
const len = std.mem.indexOfScalar(u16, utf16_data, 0) orelse utf16_data.len;
```

**Benefits:**
- More concise and readable
- Compiler can optimize better
- Handles edge cases automatically

### 2. **Path Operations: `std.fs.path.join`**

**Before (Custom Implementation):**
```zig
pub fn joinPath(buf: []u8, parts: []const []const u8) ![]const u8 {
    var pos: usize = 0;
    for (parts, 0..) |part, i| {
        if (i > 0 and part.len > 0 and part[0] != std.fs.path.sep) {
            if (pos >= buf.len) return error.PathTooLong;
            buf[pos] = std.fs.path.sep;
            pos += 1;
        }
        if (pos + part.len > buf.len) return error.PathTooLong;
        @memcpy(buf[pos .. pos + part.len], part);
        pos += part.len;
    }
    return buf[0..pos];
}
```

**After (Standard Library):**
```zig
pub fn joinPath(allocator: std.mem.Allocator, parts: []const []const u8) ![]const u8 {
    return try std.fs.path.join(allocator, parts);
}
```

**Benefits:**
- Cross-platform path separator handling
- Proper normalization (removes redundant separators)
- Less code to maintain
- Well-tested across different platforms

### 3. **File Reading: `std.fs.File.readToEndAlloc`**

**Before (Manual Read):**
```zig
pub fn readFileAlloc(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();
    
    const stat = try file.stat();
    const buffer = try allocator.alloc(u8, stat.size);
    errdefer allocator.free(buffer);
    
    const bytes_read = try file.readAll(buffer);
    if (bytes_read != stat.size) {
        return error.IncompleteRead;
    }
    
    return buffer;
}
```

**After (Standard Library):**
```zig
pub fn readFileAlloc(allocator: std.mem.Allocator, path: []const u8) ![]u8 {
    const file = try std.fs.cwd().openFile(path, .{});
    defer file.close();
    
    const max_size = std.math.maxInt(usize);
    return try file.readToEndAlloc(allocator, max_size);
}
```

**Benefits:**
- Handles edge cases (file size changes during read)
- More robust error handling
- Optimized buffer management
- Handles large files efficiently

### 4. **Unicode Conversion: `std.unicode`**

We use the standard library's UTF conversion functions directly:

```zig
// UTF-16LE to UTF-8
return try std.unicode.utf16LeToUtf8Alloc(allocator, utf16_data[0..len]);

// UTF-8 to UTF-16LE
return try std.unicode.utf8ToUtf16LeAlloc(allocator, utf8_str);
```

**Benefits:**
- Correct handling of Unicode edge cases
- Validation of encoding
- Well-tested across many use cases
- Handles surrogate pairs correctly

### 5. **Directory Operations: `std.fs.cwd().makePath`**

For creating directories recursively:

```zig
pub fn ensureDir(path: []const u8) !void {
    std.fs.cwd().makePath(path) catch |err| {
        if (err != error.PathAlreadyExists) return err;
    };
}
```

**Benefits:**
- Creates parent directories automatically
- Platform-specific permission handling
- Atomic operations where possible

## Performance Considerations

### When to Use Stack vs Heap

- **Stack buffers** (`[std.fs.max_path_bytes]u8`): For temporary paths within a function
- **Heap allocation** (`std.fs.path.join`): For paths that need to outlive the function

### Memory Management

All allocating functions in our utils follow this pattern:
1. Allocator is explicitly passed
2. Caller is responsible for freeing
3. Document in comments: "allocates memory"

Example:
```zig
/// Join path components using standard library (allocates memory)
pub fn joinPath(allocator: std.mem.Allocator, parts: []const []const u8) ![]const u8 {
    return try std.fs.path.join(allocator, parts);
}
```

## Testing

We maintain tests for our utility wrappers to ensure they work as expected:

```zig
test "utf16LeToUtf8Alloc with null terminator" {
    const allocator = std.testing.allocator;
    
    const utf16_bytes = [_]u8{ 't', 0, 'e', 0, 's', 0, 't', 0, 0, 0 };
    const result = try utf16LeToUtf8Alloc(allocator, &utf16_bytes);
    defer allocator.free(result);
    
    try std.testing.expectEqualStrings("test", result);
}
```

## Best Practices

1. **Always prefer standard library** unless there's a compelling reason not to
2. **Document allocations** in function comments
3. **Use descriptive test names** that explain what's being tested
4. **Keep wrappers minimal** - just enough to adapt the API to our needs
5. **Leverage error unions** for clear error handling

## Common Pitfalls

### 1. `std.mem.bytesAsSlice` and Alignment

**Issue:** `std.mem.bytesAsSlice` requires that the byte slice length is exactly divisible by the target type's size, otherwise it panics with "exact division produced remainder".

**Example Problem:**
```zig
// WRONG: table_buffer contains both entries AND filename table
const table_entries = std.mem.bytesAsSlice(DarcTableEntry, table_buffer);
// Panic if table_buffer.len % sizeof(DarcTableEntry) != 0
```

**Solution:**
```zig
// CORRECT: Slice to only the entries portion first
const entries_bytes = table_buffer[0..filename_table_offset];
const table_entries = std.mem.bytesAsSlice(DarcTableEntry, entries_bytes);
```

**Key Takeaway:** Always ensure the byte slice is the exact size needed before calling `bytesAsSlice`.

### 2. Memory Aliasing with `std.fmt.bufPrint`

**Issue:** `std.fmt.bufPrint` (and underlying `@memcpy`) panics with "@memcpy arguments alias" when the destination buffer overlaps with any of the source arguments.

**Example Problem:**
```zig
// WRONG: Reading from and writing to the same buffer
const new_path = try std.fmt.bufPrint(
    base_path_buf,
    "{s}{s}{c}",
    .{ base_path_buf[0..base_len], filename, '/' },  // Aliasing!
);
```

**Solution:**
```zig
// CORRECT: Manually append to avoid aliasing
var new_len = base_len;
@memcpy(base_path_buf[new_len .. new_len + filename.len], filename);
new_len += filename.len;
base_path_buf[new_len] = std.fs.path.sep;
new_len += 1;
```

**Key Takeaway:** Never use `std.fmt.bufPrint` when the destination buffer is also a source argument. Manually build the string instead.

## Future Optimizations

Potential areas for further optimization:

1. **Memory pools**: For frequently allocated/deallocated small objects
2. **Buffered I/O**: When writing many small chunks (requires Zig std lib updates)
3. **Arena allocators**: For batch operations that can be freed together
4. **Vectorized operations**: For UTF conversion in hot paths

## References

- [Zig Standard Library Documentation](https://ziglang.org/documentation/master/std/)
- [std.fs.path](https://ziglang.org/documentation/master/std/#std.fs.path)
- [std.unicode](https://ziglang.org/documentation/master/std/#std.unicode)
- [std.mem](https://ziglang.org/documentation/master/std/#std.mem)

