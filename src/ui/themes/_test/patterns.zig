//! Tests: the presets' colors, made linear by their tags.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const metadesk = @import("rstd").metadesk;
const patterns = @import("../patterns.zig");
const presets = @import("../presets.zig");

const testing = std.testing;

fn presetPatterns(arena: std.mem.Allocator, p: *const presets.Preset) ![]const core.ThemePattern {
    var out: std.ArrayList(core.ThemePattern) = .empty;
    const parsed = try metadesk.parseText(arena, "", p.cfg);
    try testing.expectEqual(@as(usize, 0), parsed.msgs.len);
    try patterns.appendTree(arena, &out, parsed.root);
    return out.items;
}

fn find(ps: []const core.ThemePattern, tags: []const []const u8) !core.ThemePattern {
    for (ps) |p| {
        if (p.tags.len != tags.len) continue;
        for (p.tags, tags) |a, b| {
            if (!std.mem.eql(u8, a, b)) break;
        } else return p;
    }
    return error.TestUnexpectedResult;
}

test "themes: the dark preset is linear by its tags, alpha as written" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const ps = try presetPatterns(arena.allocator(), presets.default);
    try testing.expectEqual(@as(usize, 69), ps.len);
    try testing.expectEqualStrings("background", ps[0].tags[0]);
    // 0x1f is 31/255 in sRGB, about 0.0137 in linear light
    try testing.expectApproxEqAbs(@as(f32, 0.0137), ps[0].linear.r, 1e-3);
    try testing.expectEqual(@as(f32, 1), ps[0].linear.a);
    const shadow = try find(ps, &.{"drop_shadow"});
    try testing.expectEqual(@as(f32, 0), shadow.linear.r);
    try testing.expectApproxEqAbs(@as(f32, 127.0 / 255.0), shadow.linear.a, 1e-6);
    const fresh = try find(ps, &.{ "floating", "background", "fresh" });
    try testing.expectApproxEqAbs(@as(f32, 0x5f) / 255, fresh.linear.a, 1e-6);
}

test "themes: a short value has its zeros in front, as the light preset writes black" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const light = presets.fromDisplayName("Default (Light)") orelse return error.TestUnexpectedResult;
    const ps = try presetPatterns(arena.allocator(), light);
    const text = try find(ps, &.{"text"});
    try testing.expectEqual(@as(f32, 0), text.linear.r);
    try testing.expectEqual(@as(f32, 1), text.linear.a);
    const inactive = try find(ps, &.{ "inactive", "background" });
    try testing.expectApproxEqAbs(@as(f32, 0xb) / 255, inactive.linear.a, 1e-6);
}

test "themes: every preset reads, and has the colors of text and background" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    for (&presets.table) |*p| {
        const ps = try presetPatterns(arena.allocator(), p);
        try testing.expect(ps.len > 50);
        _ = try find(ps, &.{"text"});
        _ = try find(ps, &.{"background"});
        _ = try find(ps, &.{"code_keyword"});
    }
}

test "themes: a value that is no number is 0" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const p = try patterns.of(arena.allocator(), " tab  border ", "red");
    try testing.expectEqual(@as(usize, 2), p.tags.len);
    try testing.expectEqualStrings("tab", p.tags[0]);
    try testing.expectEqualStrings("border", p.tags[1]);
    try testing.expectEqual(@as(f32, 0), p.linear.a);
}
