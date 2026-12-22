//! `EV_View`: which nodes of a tree are expanded, as a table of nodes by
//! key, each linked under its parent in the order of its ID. Ported from
//! the RAD Debugger's `eval_visualization/eval_visualization_core.c`
//! ("View Functions") at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const viz = @import("core.zig");

const Allocator = std.mem.Allocator;
const Key = viz.Key;
const View = @This();

/// `EV_ExpandNode`.
pub const ExpandNode = struct {
    first: ?*ExpandNode = null,
    last: ?*ExpandNode = null,
    next: ?*ExpandNode = null,
    prev: ?*ExpandNode = null,
    parent: ?*ExpandNode = null,
    key: Key = .{},
    expanded: bool = false,
};

arena_state: std.heap.ArenaAllocator,
nodes: std.AutoHashMapUnmanaged(Key, *ExpandNode) = .empty,
free_node: ?*ExpandNode = null,

/// `ev_view_alloc`.
pub fn init(gpa: Allocator) View {
    return .{ .arena_state = .init(gpa) };
}

/// `ev_view_release`.
pub fn deinit(view: *View) void {
    view.arena_state.deinit();
}

/// `ev_expand_node_from_key`.
pub fn expandNodeFromKey(view: *const View, key: Key) ?*ExpandNode {
    return view.nodes.get(key);
}

/// `ev_expansion_from_key`.
pub fn expansionFromKey(view: *const View, key: Key) bool {
    const node = view.expandNodeFromKey(key) orelse return false;
    return node.expanded;
}

/// `ev_key_set_expansion`: `key` expanded or collapsed, linked under
/// `parent_key`'s node where there is one. A collapsed node with no
/// children is freed.
pub fn setExpansion(view: *View, parent_key: Key, key: Key, expanded: bool) Allocator.Error!void {
    const a = view.arena_state.allocator();
    const parent_node = view.expandNodeFromKey(parent_key);
    var node = view.expandNodeFromKey(key);

    // make a node where one is needed
    if (node == null and expanded) {
        const n = if (view.free_node) |f| blk: {
            view.free_node = f.next;
            break :blk f;
        } else try a.create(ExpandNode);
        n.* = .{ .key = key };
        try view.nodes.put(a, key, n);
        if (parent_node) |p| {
            var prev: ?*ExpandNode = null;
            var it = p.first;
            while (it) |c| : (it = c.next) {
                if (c.key.child_id < key.child_id) prev = c else break;
            }
            insertAfter(p, prev, n);
            n.parent = p;
        }
        node = n;
    }

    const n = node orelse return;
    n.key = key;
    n.expanded = expanded;

    // free a node no longer needed
    if (!expanded and n.first == null) {
        _ = view.nodes.remove(key);
        if (parent_node) |p| remove(p, n);
        n.next = view.free_node;
        view.free_node = n;
    }
}

/// `DLLInsert_NP`: `n` after `prev`, or first where `prev` is null.
fn insertAfter(p: *ExpandNode, prev: ?*ExpandNode, n: *ExpandNode) void {
    if (prev) |pv| {
        n.next = pv.next;
        n.prev = pv;
        if (pv.next) |nx| nx.prev = n else p.last = n;
        pv.next = n;
    } else {
        n.next = p.first;
        n.prev = null;
        if (p.first) |f| f.prev = n else p.last = n;
        p.first = n;
    }
}

/// `DLLRemove_NP`.
fn remove(p: *ExpandNode, n: *ExpandNode) void {
    if (n.prev) |pv| pv.next = n.next else p.first = n.next;
    if (n.next) |nx| nx.prev = n.prev else p.last = n.prev;
    n.next = null;
    n.prev = null;
}
