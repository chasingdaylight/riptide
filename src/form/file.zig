//! The form file: a form as ZON text

const std = @import("std");

const Form = @import("Form.zig");

/// The extension of a form file
pub const extension = ".rform";

/// The form `source` holds; its strings are allocated in `arena`.
/// On `error.ParseZon`, `diagnostics` says what is wrong and where.
pub fn parse(
    arena: std.mem.Allocator,
    gpa: std.mem.Allocator,
    source: [:0]const u8,
    diagnostics: *std.zon.parse.Diagnostics,
) error{ OutOfMemory, ParseZon }!Form {
    return std.zon.parse.fromSlice(Form, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = diagnostics,
    });
}

/// Writes `form` as the text of a form file: a control to a line, and
/// nothing that is as a new form or control has it
pub fn write(form: *const Form, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    try writer.print(".{{\n    .name = \"{f}\",\n", .{std.zig.fmtString(form.name)});
    if (form.title.len != 0) try writer.print("    .title = \"{f}\",\n", .{std.zig.fmtString(form.title)});
    try writer.print("    .width = {d},\n    .height = {d},\n", .{ form.width, form.height });
    if (!form.quit_on_close) try writer.writeAll("    .quit_on_close = false,\n");
    if (form.controls.len != 0) {
        try writer.writeAll("    .controls = .{\n");
        for (form.controls) |*control| {
            try writer.print("        .{{ .kind = .{t}, .name = \"{f}\"", .{ control.kind, std.zig.fmtString(control.name) });
            if (control.text.len != 0) try writer.print(", .text = \"{f}\"", .{std.zig.fmtString(control.text)});
            try writer.print(", .x = {d}, .y = {d}, .width = {d}, .height = {d}", .{ control.x, control.y, control.width, control.height });
            if (control.events.len == 1) try writer.print(", .events = .{{.{t}}}", .{control.events[0]});
            if (control.events.len > 1) {
                try writer.writeAll(", .events = .{");
                for (control.events, 0..) |event, i| try writer.print("{s} .{t}", .{ if (i == 0) "" else ",", event });
                try writer.writeAll(" }");
            }
            try writer.writeAll(" },\n");
        }
        try writer.writeAll("    },\n");
    }
    try writer.writeAll("}\n");
}

/// The name of a form's file without its directory and extension:
/// what the generated files are named after
pub fn stem(path: []const u8) []const u8 {
    const base = std.Io.Dir.path.basename(path);
    return if (std.mem.endsWith(u8, base, extension)) base[0 .. base.len - extension.len] else std.Io.Dir.path.stem(base);
}
