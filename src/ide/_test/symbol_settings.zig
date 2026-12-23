//! Tests: the symbol settings of the user file (#387), read, written and
//! read back.

const std = @import("std");
const symbol_settings = @import("../symbol_settings.zig");
const symbols = @import("../../debug/__root__.zig").info.symbols;

const testing = std.testing;

test "symbol settings: Microsoft's server and downloads when the file says nothing" {
    var s = try symbol_settings.Owned.read(testing.allocator, "recent_project: { path: \"C:/p\" }\n");
    defer s.deinit();
    try testing.expect(s.value.download);
    try testing.expectEqual(@as(usize, 1), s.value.path.len);
    try testing.expectEqualStrings(symbols.microsoft, s.value.path[0]);
}

test "symbol settings: a list and downloads off, written and read back" {
    var s = try symbol_settings.Owned.read(testing.allocator,
        \\auto_download_debug_info: 0
        \\symbol_path: { "C:/symbols", "https://symbols.example.invalid/s" }
        \\
    );
    defer s.deinit();
    try testing.expect(!s.value.download);
    try testing.expectEqual(@as(usize, 2), s.value.path.len);
    try testing.expectEqualStrings("C:/symbols", s.value.path[0]);
    try testing.expectEqualStrings("https://symbols.example.invalid/s", s.value.path[1]);
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    var again = try symbol_settings.Owned.read(testing.allocator, out);
    defer again.deinit();
    try testing.expect(!again.value.download);
    try testing.expectEqual(@as(usize, 2), again.value.path.len);
    try testing.expectEqualStrings("https://symbols.example.invalid/s", again.value.path[1]);
}

test "symbol settings: an empty list stays empty, and takes nothing after it" {
    var s = symbol_settings.Owned.init(testing.allocator);
    defer s.deinit();
    s.value.path = &.{};
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    const text = try std.mem.concat(testing.allocator, u8, &.{ out, "recent_project: { path: \"C:/p\" }\n" });
    defer testing.allocator.free(text);
    var again = try symbol_settings.Owned.read(testing.allocator, text);
    defer again.deinit();
    try testing.expect(again.value.download);
    try testing.expectEqual(@as(usize, 0), again.value.path.len);
}
