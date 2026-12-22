//! The commands a lister shows for what was typed: those listed in menus
//! and palettes (or those with a filter tag), whose display name,
//! description, search tags or a binding hold every part of it.
//!
//! After the `commands` collection's `E_TYPE_EXPAND_INFO_FUNCTION_DEF`
//! (`src/raddbg/raddbg_eval.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const fuzzy = @import("rstd").rgl.drawlist.fuzzy;
const KeyMap = @import("KeyMap.zig");
const Item = @import("Item.zig");
const Spec = @import("Spec.zig");

const Allocator = std.mem.Allocator;

/// The commands of `specs` to show, in their order: with `filter_tag`
/// empty those listed in the interface, else those with that filter tag;
/// each matching all of `needle`'s parts somewhere.
pub fn listed(arena: Allocator, specs: []const Spec, key_map: *const KeyMap, filter_tag: []const u8, needle: []const u8) Allocator.Error![]const *const Spec {
    var out: std.ArrayList(*const Spec) = .empty;
    for (specs) |*s| {
        const show = if (filter_tag.len == 0) s.list_in_ui else s.hasFilterTag(filter_tag);
        if (!show) continue;
        if ((try fuzzy.find(arena, needle, s.display_name)).all() or
            (try fuzzy.find(arena, needle, s.description)).all() or
            (try fuzzy.find(arena, needle, s.search_tags)).all() or
            try bindingMatches(arena, key_map, s.name, needle))
        {
            try out.append(arena, s);
        }
    }
    return out.items;
}

fn bindingMatches(arena: Allocator, key_map: *const KeyMap, name: []const u8, needle: []const u8) Allocator.Error!bool {
    for (key_map.entries.items) |e| {
        if (!std.mem.eql(u8, e.name, name)) continue;
        if ((try fuzzy.find(arena, needle, try e.binding.string(arena))).all()) return true;
    }
    return false;
}

/// The items of `items` whose name or detail holds every part of
/// `needle`, in their order; at most `max` of them.
pub fn listedItems(arena: Allocator, items: []const Item, needle: []const u8, max: usize) Allocator.Error![]const *const Item {
    var out: std.ArrayList(*const Item) = .empty;
    for (items) |*it| {
        if (out.items.len >= max) break;
        if ((try fuzzy.find(arena, needle, it.name)).all() or (try fuzzy.find(arena, needle, it.detail)).all()) try out.append(arena, it);
    }
    return out.items;
}
