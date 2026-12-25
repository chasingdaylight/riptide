//! The auto hooks a type has: the hook expressions of the IR context's
//! map whose type name is the type's, then those whose pattern its name
//! fits (`?` taking any text, nested brackets kept whole, and naming its
//! comma-separated parts), cached per type. Ported from the RAD
//! Debugger's `eval/eval_core.c` (`e_push_auto_hook_matches_from_type_key`,
//! `e_auto_hook_matches_from_type_key`) at d33d0a49 (MIT; Epic Games
//! Tools).

const std = @import("std");
const core = @import("core.zig");
const maps = @import("maps.zig");
const strings = @import("strings.zig");
const bundles = @import("bundles.zig");
const type_string = @import("types/string.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const Error = core.Error;
const AutoHookMatch = maps.AutoHookMatch;
const AutoHookWildcardInst = maps.AutoHookWildcardInst;

fn isSpace(b: u8) bool {
    return std.mem.findScalar(u8, maps.whitespace, b) != null;
}

/// `e_push_auto_hook_matches_from_type_key`.
pub fn pushMatchesFromTypeKey(c: *Ctx, a: Allocator, type_key: core.TypeKey) Error![]const AutoHookMatch {
    const map = c.ir.auto_hook_map orelse return &.{};
    var matches: std.ArrayList(AutoHookMatch) = .empty;
    const ts = std.mem.trim(u8, try type_string.fromKey(c, a, type_key), maps.whitespace);

    if (map.exact.get(ts)) |nodes| {
        for (nodes.items) |n| try matches.append(a, .{ .expr = (try bundles.parseFromString(c, n.expr_string)).expr });
    }

    for (map.patterns.items) |node| {
        var insts: std.ArrayList(AutoHookWildcardInst) = .empty;
        var fits = true;
        var scan: usize = 0;
        const parts = node.type_pattern;
        for (parts, 0..) |part, pi| {
            if (!fits) break;
            while (scan < ts.len and isSpace(ts[scan])) scan += 1;
            if (part.string.len == 0) {
                // a wildcard: up to the next part, brackets kept whole
                const has_next = pi + 1 < parts.len;
                const terminator: []const u8 = if (has_next) parts[pi + 1].string else "";
                var depth: [4]u64 = @splat(0);
                var start = scan;
                var name_idx: usize = 0;
                var done = false;
                while (!done and scan < ts.len) {
                    const ch = ts[scan];
                    switch (ch) {
                        '{' => depth[0] += 1,
                        '(' => depth[1] += 1,
                        '<' => depth[2] += 1,
                        '[' => depth[3] += 1,
                        else => {
                            var closed = false;
                            if (std.mem.findScalar(u8, "})>]", ch)) |ci| {
                                if (depth[ci] > 0) {
                                    depth[ci] -= 1;
                                    closed = true;
                                }
                            }
                            if (closed) {} else if (!has_next) {
                                done = true;
                                scan = ts.len;
                            } else if (strings.matchSloppy(terminator, ts[scan..])) {
                                done = true;
                            }
                        },
                    }
                    const comma = scan < ts.len and ts[scan] == ',';
                    if ((comma or done) and std.mem.allEqual(u64, &depth, 0)) {
                        const inst_string = std.mem.trim(u8, ts[@min(start, scan)..scan], maps.whitespace);
                        start = scan + 1;
                        const name = if (name_idx < part.wildcard_inst_names.len) part.wildcard_inst_names[name_idx] else "";
                        name_idx += 1;
                        try insts.append(a, .{ .name = name, .inst_expr = (try bundles.parseFromString(c, inst_string)).expr });
                    }
                    if (done) break;
                    scan += 1;
                }
            } else {
                const end = @min(scan + part.string.len, ts.len);
                if (!std.mem.eql(u8, ts[scan..end], part.string)) {
                    fits = false;
                } else {
                    scan += part.string.len;
                }
            }
        }
        if (fits and scan < ts.len) fits = false;
        if (fits) try matches.append(a, .{ .expr = (try bundles.parseFromString(c, node.expr_string)).expr, .wildcard_insts = insts.items });
    }
    if (matches.items.len == 0) if (map.fallback) |f| if (try f(c, a, type_key)) |s| {
        try matches.append(a, .{ .expr = (try bundles.parseFromString(c, s)).expr });
    };
    return matches.items;
}

/// `e_auto_hook_matches_from_type_key`: cached per type.
pub fn matchesFromTypeKey(c: *Ctx, type_key: core.TypeKey) Error![]const AutoHookMatch {
    if (c.type_auto_hooks.get(type_key)) |m| return m;
    const m = try pushMatchesFromTypeKey(c, c.arena(), type_key);
    try c.type_auto_hooks.put(c.arena(), type_key, m);
    return m;
}
