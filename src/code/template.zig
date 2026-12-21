//! A new form's files, empty, in the one layout the designer writes them;
//! the writer then puts the form into them as into any other.

const std = @import("std");

const Layout = @import("Layout.zig");
const syntax = @import("syntax.zig");

/// The files of an empty form in `language`, in `Layout.Part`'s order.
/// `stem` is what the files are named by (`hello` of `hello.form.c`);
/// `name` is the identifier made of it.
pub fn texts(arena: std.mem.Allocator, language: syntax.Language, stem: []const u8, name: []const u8) error{OutOfMemory}![2][]const u8 {
    var result: [2][]const u8 = .{ "", "" };
    switch (language) {
        .zig => result[@backingInt(Layout.Part.body)] = try arena.print(
            \\//! The form {[stem]s}, made with RIPTIDE: the designer reads and edits
            \\//! this file.
            \\
            \\const riptide_form = @import("riptide_form.zig");
            \\const handlers = @import("{[stem]s}.zig");
            \\
            \\pub const Control = enum {{}};
            \\
            \\pub const form: riptide_form.Form = .{{
            \\    .title = "",
            \\    .width = 480,
            \\    .height = 320,
            \\    .controls = &.{{}},
            \\}};
            \\
        , .{ .stem = stem }),
        .c => {
            const upper = try std.ascii.allocUpperString(arena, name);
            result[@backingInt(Layout.Part.header)] = try arena.print(
                \\// The form {[stem]s}, made with RIPTIDE: the designer reads and
                \\// edits this file and {[stem]s}.form.c.
                \\#ifndef {[upper]s}_FORM_H
                \\#define {[upper]s}_FORM_H
                \\
                \\#include "riptide_form.h"
                \\
                \\enum {{
                \\    {[upper]s}_COUNT
                \\}};
                \\
                \\extern const RiptideFormDesc {[name]s}_form;
                \\
                \\#endif // {[upper]s}_FORM_H
                \\
            , .{ .stem = stem, .name = name, .upper = upper });
            result[@backingInt(Layout.Part.body)] = try arena.print(
                \\// The form {[stem]s}, made with RIPTIDE: the designer reads and
                \\// edits this file and {[stem]s}.form.h.
                \\#include "{[stem]s}.form.h"
                \\
                \\static const RiptideControl {[name]s}_controls[{[upper]s}_COUNT] = {{
                \\}};
                \\
                \\const RiptideFormDesc {[name]s}_form = {{
                \\    .title = L"",
                \\    .width = 480,
                \\    .height = 320,
                \\    .controls = {[name]s}_controls,
                \\    .count = {[upper]s}_COUNT,
                \\}};
                \\
            , .{ .stem = stem, .name = name, .upper = upper });
        },
    }
    return result;
}
