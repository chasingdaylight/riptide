//! What the tests of reading and writing forms share

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

pub const examples_dir = @import("build_options").examples_dir;
const testing = std.testing;

/// An example's form, read
pub fn example(arena: std.mem.Allocator, path: []const u8) !Source {
    const io = testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, examples_dir, .{});
    defer dir.close(io);
    const where = try files.paths(arena, path);
    var diagnostic: read.Diagnostic = .{};
    return files.load(arena, io, dir, &where, &diagnostic);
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
