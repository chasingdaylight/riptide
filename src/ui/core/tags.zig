//! Style tags and theme colors. Pushing a tag pushes a tags key, the hash of
//! the tags on the stack down to the last `"."`; a color is looked up by a
//! tags key and a name, matched against the theme's patterns, and cached
//! with a current value that moves toward its target over frames.
//!
//! After `UI_TagsCacheNode`, `UI_ThemePatternCacheNode`,
//! `ui__push_tags_key_from_appended_string`, `ui__pop_tags_key`,
//! `ui_top_tag` to `ui_set_next_tag`, `ui_push_tagf`, `ui_top_tags_key`,
//! `ui_color_from_name`, `ui_color_from_tags_key_extras` and
//! `ui_color_from_tags_key_name` (`src/ui/ui_core.h`, `ui_core.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const key_mod = @import("key.zig");
const theme = @import("theme.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const Key = key_mod.Key;
const RGBAf32 = base.RGBAf32;

/// `UI_ThemePatternCacheNode`
pub const ThemeNode = struct {
    key: Key,
    last_build_index_accessed: u64 = 0,
    target_rgba: RGBAf32 = .blank,
    current_rgba: RGBAf32 = .blank,
};

/// The colors looked up, by the key of their tags and name.
pub const ThemeCache = struct {
    nodes: std.AutoHashMapUnmanaged(u64, *ThemeNode) = .empty,
    free: std.ArrayList(*ThemeNode) = .empty,

    pub fn deinit(self: *ThemeCache, gpa: Allocator) void {
        self.nodes.deinit(gpa);
        self.free.deinit(gpa);
    }

    /// Drops the colors not looked up in the last two builds (the
    /// reference's walk of its least recently used list).
    pub fn prune(self: *ThemeCache, gpa: Allocator, scratch: Allocator, build_index: u64) Allocator.Error!void {
        var stale: std.ArrayList(u64) = .empty;
        var it = self.nodes.iterator();
        while (it.next()) |e| {
            if (e.value_ptr.*.last_build_index_accessed + 2 < build_index) try stale.append(scratch, e.key_ptr.*);
        }
        try self.free.ensureUnusedCapacity(gpa, stale.items.len);
        for (stale.items) |k| {
            const kv = self.nodes.fetchRemove(k) orelse continue;
            self.free.appendAssumeCapacity(kv.value);
        }
    }
};

/// `ui_top_tags_key`
pub fn topTagsKey(self: *const State) Key {
    const s = self.tags_key_stack.items;
    return if (s.len == 0) .zero else s[s.len - 1];
}

/// Pushes the key of the tags with `string` added, and records those tags
/// (`ui__push_tags_key_from_appended_string`). `"."` starts over.
fn pushTagsKey(self: *State, string: []const u8) Allocator.Error!void {
    const is_new_root = std.mem.eql(u8, string, ".");
    const seed: Key = if (is_new_root) .zero else topTagsKey(self);
    const key: Key = if (!is_new_root and string.len > 0) .fromString(seed, string) else seed;
    try self.tags_key_stack.append(self.gpa, key);
    if (is_new_root) return;

    const entry = try self.tags_cache.getOrPut(self.gpa, key.v);
    if (entry.found_existing) return;
    errdefer self.tags_cache.removeByPtr(entry.key_ptr);
    const arena = self.buildArena();
    var list: std.ArrayList([]const u8) = .empty;
    if (string.len != 0) try list.append(arena, try arena.dupe(u8, string));
    const s = &self.stacks.tag;
    var depth: usize = 0;
    while (s.at(depth)) |t| : (depth += 1) {
        if (std.mem.eql(u8, t, ".")) break;
        if (t.len != 0) try list.append(arena, try arena.dupe(u8, t));
    }
    entry.value_ptr.* = list.items;
}

fn popTagsKey(self: *State) void {
    _ = self.tags_key_stack.pop();
}

/// `ui_push_tag`
pub fn pushTag(self: *State, v: []const u8) Allocator.Error![]const u8 {
    try pushTagsKey(self, v);
    return self.stacks.tag.push(self.gpa, try self.buildArena().dupe(u8, v));
}

/// `ui_pop_tag`
pub fn popTag(self: *State) []const u8 {
    popTagsKey(self);
    return self.stacks.tag.pop();
}

/// `ui_set_next_tag`
pub fn setNextTag(self: *State, v: []const u8) Allocator.Error![]const u8 {
    try pushTagsKey(self, v);
    return self.stacks.tag.setNext(self.gpa, try self.buildArena().dupe(u8, v));
}

/// `ui_push_tagf`
pub fn pushTagPrint(self: *State, comptime fmt: []const u8, args: anytype) Allocator.Error!void {
    _ = try pushTag(self, try self.buildArena().print(fmt, args));
}

/// The theme's color `name` for the tags on the stack (`ui_color_from_name`).
pub fn colorFromName(self: *State, name: []const u8) Allocator.Error!RGBAf32 {
    return colorFromTagsKeyName(self, topTagsKey(self), name);
}

/// `ui_color_from_tags_key_name`
pub fn colorFromTagsKeyName(self: *State, key: Key, name: []const u8) Allocator.Error!RGBAf32 {
    return colorFromTagsKeyExtras(self, key, &.{name});
}

/// The color of the theme pattern that matches the most of `key`'s tags
/// and `extras` and has the last of `extras` (the name); its current value,
/// which moves toward a new target over frames
/// (`ui_color_from_tags_key_extras`). Clear without extras or a match.
pub fn colorFromTagsKeyExtras(self: *State, key: Key, extras: []const []const u8) Allocator.Error!RGBAf32 {
    if (extras.len == 0) return .blank;
    var final_key = key;
    for (extras) |e| final_key = .fromString(final_key, e);

    const cache = &self.theme_cache;
    var is_new = false;
    const n = cache.nodes.get(final_key.v) orelse n: {
        try cache.nodes.ensureUnusedCapacity(self.gpa, 1);
        const made = cache.free.pop() orelse try self.arena.allocator().create(ThemeNode);
        made.* = .{ .key = final_key };
        cache.nodes.putAssumeCapacityNoClobber(final_key.v, made);
        is_new = true;
        break :n made;
    };
    if (is_new or n.last_build_index_accessed < self.build_index) {
        const key_tags = self.tags_cache.get(key.v) orelse &.{};
        if (bestPattern(self, key_tags, extras)) |p| {
            n.target_rgba = p.linear;
            if (is_new) n.current_rgba = n.target_rgba;
        }
        n.last_build_index_accessed = self.build_index;
    }
    return n.current_rgba;
}

fn bestPattern(self: *const State, key_tags: []const []const u8, extras: []const []const u8) ?*const theme.ThemePattern {
    const total = key_tags.len + extras.len;
    var best: ?*const theme.ThemePattern = null;
    var best_count: usize = 0;
    for (self.theme.patterns) |*p| {
        var match_count: usize = 0;
        var name_matches = false;
        var all_in_key = true;
        for (p.tags) |ptag| {
            var in_key = false;
            for (0..total) |i| {
                const s = if (i < key_tags.len) key_tags[i] else extras[i - key_tags.len];
                if (std.mem.eql(u8, ptag, s)) {
                    if (i == total - 1) name_matches = true;
                    in_key = true;
                    match_count += 1;
                    break;
                }
            }
            if (!in_key) {
                all_in_key = false;
                break;
            }
        }
        if (name_matches and all_in_key and match_count > best_count) {
            best = p;
            best_count = match_count;
        }
        if (match_count == total) break;
    }
    return best;
}
