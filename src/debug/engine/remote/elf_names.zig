//! The names an ELF image gives its functions, for one without debug info:
//! what `export_names.zig` is for a PE image's exports.

const std = @import("std");
const rstd = @import("rstd");
const export_names = @import("../export_names.zig");
const Ctrl = @import("../Ctrl.zig");

const Allocator = std.mem.Allocator;
const Export = export_names.Export;

/// The functions of the image at `path`, by offset, in `arena`; none where
/// it does not read.
pub fn read(c: *Ctrl, arena: Allocator, path: []const u8) Allocator.Error![]const Export {
    const data = std.Io.Dir.cwd().readFileAlloc(c.io, path, arena, .unlimited) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else &.{};
    const file = rstd.elf.File.init(data) catch return &.{};
    const range = file.range() orelse return &.{};
    var out: std.ArrayList(Export) = .empty;
    var it = file.symbols();
    while (it.next()) |s| {
        if (!s.isFunction() or s.address < range.min or s.address >= range.max) continue;
        try out.append(arena, .{ .voff = @intCast(s.address - range.min), .name = s.name });
    }
    std.mem.sort(Export, out.items, {}, struct {
        fn less(_: void, a: Export, b: Export) bool {
            return a.voff < b.voff;
        }
    }.less);
    return out.items;
}
