# Changelog

All notable changes to the zarc project will be documented in this file.

## [Unreleased]

### Fixed
- **Critical:** Fixed "exact division produced remainder" panic when extracting DARC archives
  - Issue occurred when `std.mem.bytesAsSlice` was called on the entire table buffer
  - The table buffer contains both entries and filename data (not evenly divisible)
  - Now properly slices buffer to only the entries portion before conversion
  - Affects extraction of any real DARC archives
  
- **Critical:** Fixed "@memcpy arguments alias" panic during directory extraction
  - Issue occurred in `extractDirectory` when using `std.fmt.bufPrint` with overlapping memory
  - The destination buffer was also being read as a source argument
  - Now manually appends to the path buffer to avoid aliasing
  - Affects extraction of archives with nested directories

### Added
- Comprehensive standard library optimization documentation
- `STDLIB_OPTIMIZATIONS.md` with before/after comparisons
- Detailed examples of efficient std lib usage

### Changed
- Replaced custom path joining with `std.fs.path.join()`
- Replaced manual null search with `std.mem.indexOfScalar()`
- Upgraded file reading to `std.fs.File.readToEndAlloc()`
- Improved path handling throughout builder and extractor modules

### Optimized
- Reduced custom utility code by ~60%
- Better cross-platform path handling
- More efficient string operations
- Cleaner memory management patterns

## [0.1.0] - Initial Release

### Added
- DARC archive extraction functionality
- DARC archive building functionality
- UTF-16LE ↔ UTF-8 filename conversion
- Recursive directory handling
- Command-line interface
- Comprehensive test suite
- Full README documentation
- Modular architecture with separate concerns
  - `types.zig`: Core data structures
  - `extractor.zig`: Extraction logic
  - `builder.zig`: Building logic
  - `utils.zig`: Shared utilities
  - `main.zig`: CLI interface

### Technical Details
- Zig 0.15.2 compatibility
- Memory-safe implementation
- Type-safe archive format handling
- Proper error handling throughout
- Cross-platform support

