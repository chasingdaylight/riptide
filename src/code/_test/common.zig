//! What the tests of reading and writing forms share

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

const testing = std.testing;

/// The examples' files the tests read, as they were when the tests were
/// built, so that older tests never read newer examples (#475);
/// `build/__root__.zig` names them.
const example_files = std.StaticStringMap([]const u8).initComptime(.{
    .{ "hello/clear.form.c", @embedFile("examples/hello/clear.form.c") },
    .{ "hello/clear.form.h", @embedFile("examples/hello/clear.form.h") },
    .{ "hello/clear.form.zig", @embedFile("examples/hello/clear.form.zig") },
    .{ "hello/hello.form.c", @embedFile("examples/hello/hello.form.c") },
    .{ "hello/hello.form.h", @embedFile("examples/hello/hello.form.h") },
    .{ "hello/hello.form.zig", @embedFile("examples/hello/hello.form.zig") },
    .{ "hello/resources.rc", @embedFile("examples/hello/resources.rc") },
});

/// The text of the examples' file `path`
pub fn exampleText(path: []const u8) ![]const u8 {
    return example_files.get(path) orelse error.FileNotFound;
}

/// An example's form, read
pub fn example(arena: std.mem.Allocator, path: []const u8) !Source {
    const where = try files.paths(arena, path);
    var texts: [2][]const u8 = .{ "", "" };
    for (where.paths, &texts) |p, *text| if (p.len != 0) {
        text.* = try exampleText(p);
    };
    var diagnostic: read.Diagnostic = .{};
    return read.read(arena, where.language, texts, &diagnostic);
}

/// `text` with its one `old` replaced by `new`
pub fn replace(arena: std.mem.Allocator, text: []const u8, old: []const u8, new: []const u8) ![]const u8 {
    const at = std.mem.find(u8, text, old) orelse return error.TestExpectedFound;
    if (std.mem.find(u8, text[at + 1 ..], old) != null) return error.TestExpectedOnce;
    return std.mem.concat(arena, u8, &.{ text[0..at], new, text[at + old.len ..] });
}

/// The form's controls, to change
pub fn controls(arena: std.mem.Allocator, source: *const Source) ![]Form.Control {
    return arena.dupe(Form.Control, source.form.controls);
}

/// Writes `form` into `source`, expects `body` and `header`, and that they read back as `form`
pub fn expectWritten(arena: std.mem.Allocator, source: *const Source, form: *const Form, body: []const u8, header: []const u8) !void {
    const texts = try write.write(arena, source, form);
    try testing.expectEqualStrings(body, texts[0]);
    try testing.expectEqualStrings(header, texts[1]);
    _ = try files.update(arena, source, form);
}
