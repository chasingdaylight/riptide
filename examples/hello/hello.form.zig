//! The form of the hello example, made with RIPTIDE: the designer reads and
//! edits this file.

const riptide_form = @import("riptide_form.zig");
const handlers = @import("hello.zig");

pub const Control = enum { prompt, name, loud, greeting, close };

pub const form: riptide_form.Form = .{
    .title = "Hello from RIPTIDE",
    .icon = "hello.ico",
    .width = 340,
    .height = 150,
    .min_width = 340,
    .min_height = 150,
    .load = handlers.greet,
    .menu = &.{
        .{ .text = "File", .letter = 'F', .items = &.{
            .{ .text = "Clear name", .letter = 'N', .click = handlers.askClear },
            .{ .text = "Close", .letter = 'C', .shortcut = .{ .key = .w, .ctrl = true }, .click = handlers.close },
        } },
    },
    .controls = &.{
        .{ .kind = .label, .text = "Your name:", .x = 16, .y = 20, .width = 80, .height = 20 },
        .{ .kind = .textbox, .x = 100, .y = 17, .width = 224, .height = 23, .anchor = .{ .left = true, .right = true }, .change = handlers.greet },
        // read when the name changes; a click alone does nothing
        .{ .kind = .checkbox, .text = "In capitals", .x = 100, .y = 50, .width = 120, .height = 20 },
        .{ .kind = .label, .text = "Hello!", .x = 16, .y = 84, .width = 308, .height = 20, .alignment = .center },
        .{ .kind = .button, .text = "Close", .x = 236, .y = 110, .width = 88, .height = 26, .anchor = .{ .right = true, .bottom = true }, .click = handlers.close },
    },
    .tab_order = riptide_form.tabOrder(Control, &.{ .prompt, .name, .loud, .greeting, .close }),
};
