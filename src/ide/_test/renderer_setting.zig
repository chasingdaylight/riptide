//! Tests: the `renderer` setting, read and written back (#494).

const std = @import("std");
const renderer_setting = @import("../renderer_setting.zig");

const testing = std.testing;
const Renderer = renderer_setting.Renderer;

test "renderer: read and written back, auto without one or for a value not known" {
    const gpa = testing.allocator;
    try testing.expectEqual(Renderer.auto, try renderer_setting.read(gpa, ""));
    try testing.expectEqual(Renderer.software, try renderer_setting.read(gpa, "renderer: software\n"));
    try testing.expectEqual(Renderer.vulkan, try renderer_setting.read(gpa, "main_font: \"C:/f.ttf\"\nrenderer: vulkan\n"));
    try testing.expectEqual(Renderer.auto, try renderer_setting.read(gpa, "renderer: direct3d\n"));
    const text = try renderer_setting.write(gpa, .software);
    defer gpa.free(text);
    try testing.expectEqual(Renderer.software, try renderer_setting.read(gpa, text));
    const none = try renderer_setting.write(gpa, .auto);
    defer gpa.free(none);
    try testing.expectEqualStrings("", none);
}
