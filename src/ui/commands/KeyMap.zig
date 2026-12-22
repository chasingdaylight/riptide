//! Which commands keys run: a list of commands, each with a binding, read
//! from and written to config text as a top-level `keybindings` whose
//! children each hold a command's name, a key's config name and `ctrl`,
//! `shift` and `alt` as held. A command may have several bindings, and a
//! binding several commands; the first runs.
//!
//! After `cfg_key_map_from_cfg`, `cfg_key_map_node_ptr_list_from_name` and
//! `cfg_key_map_node_ptr_list_from_binding` (`src/config/config_bindings.c`)
//! and the nodes `RD_CmdKind_ResetToDefaultBindings` writes (`rd_frame`,
//! `src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const keys = @import("keys.zig");
const wm = @import("../core/wm.zig");
const Binding = @import("Binding.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const node = Node.new;
const modifier = wm.modifier;

const KeyMap = @This();

/// A command's name and a binding of it.
pub const Entry = struct { name: []const u8, binding: Binding };

gpa: Allocator,
/// The names are the map's.
entries: std.ArrayList(Entry) = .empty,

pub fn init(gpa: Allocator) KeyMap {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *KeyMap) void {
    for (self.entries.items) |e| self.gpa.free(e.name);
    self.entries.deinit(self.gpa);
}

/// The map of `defaults`.
pub fn fromEntries(gpa: Allocator, defaults: []const Entry) Allocator.Error!KeyMap {
    var self: KeyMap = .init(gpa);
    errdefer self.deinit();
    for (defaults) |e| try self.add(e.name, e.binding);
    return self;
}

/// Binds `binding` to the command `name`, after its other bindings.
pub fn add(self: *KeyMap, name: []const u8, binding: Binding) Allocator.Error!void {
    const owned = try self.gpa.dupe(u8, name);
    errdefer self.gpa.free(owned);
    try self.entries.append(self.gpa, .{ .name = owned, .binding = binding });
}

/// Drops the entry at `index`.
pub fn removeAt(self: *KeyMap, index: usize) void {
    self.gpa.free(self.entries.orderedRemove(index).name);
}

/// The command `binding` runs, if any
/// (`cfg_key_map_node_ptr_list_from_binding`).
pub fn commandOf(self: *const KeyMap, binding: Binding) ?[]const u8 {
    for (self.entries.items) |e| if (e.binding.eql(binding)) return e.name;
    return null;
}

/// The indices of the entries of the command `name`, in the map's order
/// (`cfg_key_map_node_ptr_list_from_name`).
pub fn indicesOf(self: *const KeyMap, arena: Allocator, name: []const u8) Allocator.Error![]usize {
    var out: std.ArrayList(usize) = .empty;
    for (self.entries.items, 0..) |e, i| if (std.mem.eql(u8, e.name, name)) try out.append(arena, i);
    return out.items;
}

/// The map in `text`, null when it has no `keybindings`. A binding without
/// a name is passed over, and a child that is neither a modifier nor a key
/// names the command (`cfg_key_map_from_cfg`).
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!?KeyMap {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const parsed = try metadesk.parseText(arena_state.allocator(), "", text);
    var self: KeyMap = .init(gpa);
    errdefer self.deinit();
    var found = false;
    var it = parsed.root.first;
    while (it) |list| : (it = list.next) {
        if (!std.mem.eql(u8, list.string, "keybindings")) continue;
        found = true;
        var b_it = list.first;
        while (b_it) |b| : (b_it = b.next) {
            var name: []const u8 = "";
            var binding: Binding = .{ .key = .esc };
            var has_key = false;
            var c_it = b.first;
            while (c_it) |c| : (c_it = c.next) {
                if (std.mem.eql(u8, c.string, "ctrl")) {
                    binding.modifiers |= modifier.ctrl;
                } else if (std.mem.eql(u8, c.string, "alt")) {
                    binding.modifiers |= modifier.alt;
                } else if (std.mem.eql(u8, c.string, "shift")) {
                    binding.modifiers |= modifier.shift;
                } else if (keys.fromCfgName(c.string)) |k| {
                    binding.key = k;
                    has_key = true;
                } else {
                    name = c.string;
                }
            }
            // the reference keeps a binding without a key, which no press matches
            if (name.len != 0 and has_key) try self.add(name, binding);
        }
    }
    if (!found) {
        self.deinit();
        return null;
    }
    return self;
}

/// The map as config text, which `read` reads back.
pub fn write(self: *const KeyMap, gpa: Allocator) Allocator.Error![]u8 {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try node(arena, null, "keybindings");
    for (self.entries.items) |e| {
        const b = try node(arena, root, "");
        _ = try node(arena, b, e.name);
        _ = try node(arena, b, keys.cfgName(e.binding.key));
        if (e.binding.modifiers & modifier.ctrl != 0) _ = try node(arena, b, "ctrl");
        if (e.binding.modifiers & modifier.shift != 0) _ = try node(arena, b, "shift");
        if (e.binding.modifiers & modifier.alt != 0) _ = try node(arena, b, "alt");
    }
    return metadesk.text(gpa, root);
}
