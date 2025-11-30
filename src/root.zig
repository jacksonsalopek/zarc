const std = @import("std");

// Re-export modules
pub const types = @import("types.zig");
pub const utils = @import("utils.zig");
pub const extractor = @import("extractor.zig");
pub const builder = @import("builder.zig");

// Re-export commonly used types
pub const DarcHeader = types.DarcHeader;
pub const DarcTableEntry = types.DarcTableEntry;
pub const BuildTableEntry = types.BuildTableEntry;
pub const DarcExtractor = extractor.DarcExtractor;
pub const DarcBuilder = builder.DarcBuilder;

test {
    std.testing.refAllDecls(@This());
}
