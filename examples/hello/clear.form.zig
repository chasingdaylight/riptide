//! The question the hello example asks before it clears the name, made with
//! RIPTIDE: a form that hello.zig shows as a modal dialog of hello's form.

const riptide_form = @import("riptide_form.zig");
const handlers = @import("hello.zig");

pub const Control = enum { question, clear, keep, mark };

pub const form: riptide_form.Form = .{
    .title = "Clear the name",
    .width = 260,
    .height = 90,
    .controls = &.{
        .{ .kind = .label, .text = "Clear the name you typed?", .x = 52, .y = 16, .width = 192, .height = 20 },
        .{ .kind = .button, .text = "Clear", .image = "clear.bmp", .x = 64, .y = 52, .width = 88, .height = 26, .default_button = true, .click = handlers.clearName },
        .{ .kind = .button, .text = "Keep", .x = 156, .y = 52, .width = 88, .height = 26, .click = handlers.keepName },
        .{ .kind = .picture, .image = "hello.ico", .x = 12, .y = 10, .width = 32, .height = 32 },
    },
};
