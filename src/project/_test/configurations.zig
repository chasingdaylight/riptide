//! Tests: build configurations read from the settings file and written
//! back, the current one, and what each adds to `zig build`.

const std = @import("std");
const Build = @import("../Build.zig");
const Settings = @import("../Settings.zig");
const configurations = @import("../configurations.zig");

const testing = std.testing;

const text =
    \\current_configuration: Small
    \\configuration: {name: Debug}
    \\configuration: {name: Small, optimize: ReleaseSmall, target: "x86_64-windows-gnu", options: "-Dlog=true \"-Dtitle=A B\"", arguments: "one \"two three\""}
    \\configuration: {optimize: ReleaseFast}
    \\
;

test "project configurations: read, written back, the current one" {
    var s = try Settings.read(testing.allocator, text);
    defer s.deinit();
    // one with no name is passed over
    try testing.expectEqual(@as(usize, 2), s.configurations.len);
    const now = s.current() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("Small", now.name);
    try testing.expectEqualStrings("-Dlog=true \"-Dtitle=A B\"", now.options);

    try s.select("Debug");
    const written = try s.write(testing.allocator);
    defer testing.allocator.free(written);
    var back = try Settings.read(testing.allocator, written);
    defer back.deinit();
    try testing.expectEqualStrings("Debug", (back.current() orelse return error.TestUnexpectedResult).name);
    try testing.expectEqualStrings("x86_64-windows-gnu", back.configurations[1].target);
    try testing.expectEqualStrings("one \"two three\"", back.configurations[1].arguments);

    // a name not listed: the first
    try back.select("Gone");
    try testing.expectEqualStrings("Debug", (back.current() orelse return error.TestUnexpectedResult).name);

    // none: one with nothing set is written, to show what can be
    var none: Settings = .init(testing.allocator);
    defer none.deinit();
    try testing.expectEqual(@as(?configurations.Configuration, null), none.current());
    const shown = try none.write(testing.allocator);
    defer testing.allocator.free(shown);
    try testing.expect(std.mem.find(u8, shown, "configuration") != null);
    var shown_back = try Settings.read(testing.allocator, shown);
    defer shown_back.deinit();
    try testing.expectEqualStrings("Default", shown_back.configurations[0].name);
}

test "project configurations: what they add to zig build" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s = try Settings.read(testing.allocator, text);
    defer s.deinit();
    const small = s.configurations[1];
    try expectArgs(&.{ "zig", "build", "-Doptimize=ReleaseSmall", "-Dtarget=x86_64-windows-gnu", "-Dlog=true", "-Dtitle=A B" }, try Build.args(a, .build, "zig", "", small));
    try expectArgs(&.{ "zig", "build", "demo", "-Doptimize=ReleaseSmall", "-Dtarget=x86_64-windows-gnu", "-Dlog=true", "-Dtitle=A B", "--", "one", "two three" }, try Build.args(a, .run, "zig", "demo", small));
    try expectArgs(&.{ "zig", "build", "run" }, try Build.args(a, .run, "zig", "run", s.configurations[0]));
    try expectArgs(&.{ "zig", "build" }, try Build.args(a, .build, "zig", "", null));
}

test "project configurations: the step that builds is the current one's, or the project's" {
    var s = try Settings.read(testing.allocator,
        \\build_step: all
        \\current_configuration: Part
        \\configuration: {name: Whole}
        \\configuration: {name: Part, build_step: interface, options: "-Dpart"}
        \\
    );
    defer s.deinit();
    try testing.expectEqualStrings("interface", s.buildStep());
    try testing.expectEqualStrings("run", s.runStep());
    const written = try s.write(testing.allocator);
    defer testing.allocator.free(written);
    var back = try Settings.read(testing.allocator, written);
    defer back.deinit();
    try testing.expectEqualStrings("interface", back.buildStep());
    try back.select("Whole");
    try testing.expectEqualStrings("all", back.buildStep());
}

fn expectArgs(want: []const []const u8, got: []const []const u8) !void {
    try testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try testing.expectEqualStrings(w, g);
}
