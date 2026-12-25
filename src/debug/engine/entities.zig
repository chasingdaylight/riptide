//! The entity store: the tree of processes, threads and modules and what
//! hangs off them, kept as the control thread's events say. Ported from
//! the RAD Debugger's `dbg_engine/dbg_engine_core.h` (`D_Entity`) and
//! `dbg_engine/dbg_engine_ctrl.c` ("Entity Functions",
//! `d_entity_store_apply_events`) at d33d0a49 (MIT; Epic Games Tools). The
//! tree has no server level: processes hang off the root.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const Range = rstd.demon.Range;
const Handle = types.Handle;
const EntityKind = types.EntityKind;
const EntityId = types.EntityId;
const Event = types.Event;

/// `D_Entity`.
pub const Entity = struct {
    first: ?*Entity = null,
    last: ?*Entity = null,
    next: ?*Entity = null,
    prev: ?*Entity = null,
    parent: ?*Entity = null,
    kind: EntityKind = .null,
    id: EntityId = 0,
    arch: Arch = .null,
    is_frozen: bool = false,
    rgba: u32 = 0,
    handle: Handle = .zero,
    os_id: u64 = 0,
    vaddr_range: Range = .{},
    stack_base: u64 = 0,
    timestamp: u64 = 0,
    bp_flags: types.BreakpointFlags = .{},
    string: []const u8 = "",
    tls_root_vaddr: u64 = 0,
    tls_index: u64 = 0,
    tls_offset: u64 = 0,
    src_msg_id: types.MsgId = 0,

    /// `d_entity_child_from_kind`: the first child of `kind`.
    pub fn childFromKind(e: *const Entity, kind: EntityKind) ?*Entity {
        var c = e.first;
        while (c) |child| : (c = child.next) {
            if (child.kind == kind) return child;
        }
        return null;
    }

    /// `d_entity_ancestor_from_kind`.
    pub fn ancestorFromKind(e: *const Entity, kind: EntityKind) ?*Entity {
        var p = e.parent;
        while (p) |a| : (p = a.parent) {
            if (a.kind == kind) return a;
        }
        return null;
    }

    /// `d_process_from_entity`: the entity if a process, else its process.
    pub fn process(e: *Entity) ?*Entity {
        return if (e.kind == .process) e else e.ancestorFromKind(.process);
    }

    /// `d_module_from_process_vaddr`.
    pub fn moduleFromVaddr(proc: *const Entity, vaddr: u64) ?*Entity {
        var c = proc.first;
        while (c) |child| : (c = child.next) {
            if (child.kind == .module and child.vaddr_range.min <= vaddr and vaddr < child.vaddr_range.max) return child;
        }
        return null;
    }

    /// The children of `kind`, in order.
    pub fn children(e: *const Entity, arena: Allocator, kind: EntityKind) Allocator.Error![]*Entity {
        var list: std.ArrayList(*Entity) = .empty;
        var c = e.first;
        while (c) |child| : (c = child.next) {
            if (child.kind == kind) try list.append(arena, child);
        }
        return list.items;
    }
};

/// `D_EntityCtxRWStore`.
pub const Store = struct {
    gpa: Allocator,
    root: *Entity,
    by_handle: std.AutoHashMapUnmanaged(Handle, *Entity) = .empty,
    by_id: std.AutoHashMapUnmanaged(EntityId, *Entity) = .empty,
    id_gen: EntityId = 0,
    kind_counts: [@typeInfo(EntityKind).@"enum".field_names.len]u64 = @splat(0),

    pub fn init(gpa: Allocator) Allocator.Error!Store {
        const root = try gpa.create(Entity);
        root.* = .{ .kind = .root };
        return .{ .gpa = gpa, .root = root };
    }

    pub fn deinit(s: *Store) void {
        s.freeTree(s.root);
        s.by_handle.deinit(s.gpa);
        s.by_id.deinit(s.gpa);
    }

    fn freeTree(s: *Store, e: *Entity) void {
        var c = e.first;
        while (c) |child| {
            c = child.next;
            s.freeTree(child);
        }
        s.gpa.free(e.string);
        s.gpa.destroy(e);
    }

    /// `d_entity_alloc`.
    pub fn alloc(s: *Store, parent: *Entity, kind: EntityKind, arch: Arch, handle: Handle, os_id: u64) Allocator.Error!*Entity {
        try s.by_handle.ensureUnusedCapacity(s.gpa, 1);
        try s.by_id.ensureUnusedCapacity(s.gpa, 1);
        const e = try s.gpa.create(Entity);
        s.id_gen += 1;
        e.* = .{ .kind = kind, .id = s.id_gen, .arch = arch, .handle = handle, .os_id = os_id, .parent = parent };
        e.prev = parent.last;
        if (parent.last) |l| l.next = e else parent.first = e;
        parent.last = e;
        if (!handle.isZero()) {
            const gop = s.by_handle.getOrPutAssumeCapacity(handle);
            if (!gop.found_existing) gop.value_ptr.* = e;
        }
        s.by_id.putAssumeCapacity(e.id, e);
        s.kind_counts[@backingInt(kind)] += 1;
        return e;
    }

    /// `d_entity_release`: the entity and its subtree.
    pub fn release(s: *Store, e: *Entity) void {
        if (e == s.root) return;
        if (e.parent) |p| {
            if (e.prev) |pr| pr.next = e.next else p.first = e.next;
            if (e.next) |nx| nx.prev = e.prev else p.last = e.prev;
        }
        s.releaseTree(e);
    }

    fn releaseTree(s: *Store, e: *Entity) void {
        var c = e.first;
        while (c) |child| {
            c = child.next;
            s.releaseTree(child);
        }
        if (!e.handle.isZero()) {
            if (s.by_handle.get(e.handle)) |got| {
                if (got == e) _ = s.by_handle.remove(e.handle);
            }
        }
        _ = s.by_id.remove(e.id);
        s.kind_counts[@backingInt(e.kind)] -= 1;
        s.gpa.free(e.string);
        s.gpa.destroy(e);
    }

    /// `d_entity_equip_string`.
    pub fn equipString(s: *Store, e: *Entity, string: []const u8) Allocator.Error!void {
        const copy = try s.gpa.dupe(u8, string);
        s.gpa.free(e.string);
        e.string = copy;
    }

    /// `d_entity_from_handle`.
    pub fn fromHandle(s: *const Store, handle: Handle) ?*Entity {
        if (handle.isZero()) return null;
        return s.by_handle.get(handle);
    }

    /// `d_entity_from_id`.
    pub fn fromId(s: *const Store, id: EntityId) ?*Entity {
        return s.by_id.get(id);
    }

    pub fn count(s: *const Store, kind: EntityKind) u64 {
        return s.kind_counts[@backingInt(kind)];
    }

    /// `d_entity_array_from_kind`: every entity of `kind`, depth first.
    pub fn ofKind(s: *const Store, arena: Allocator, kind: EntityKind) Allocator.Error![]*Entity {
        var list: std.ArrayList(*Entity) = .empty;
        try collect(arena, &list, s.root, kind);
        return list.items;
    }

    fn collect(arena: Allocator, list: *std.ArrayList(*Entity), e: *Entity, kind: EntityKind) Allocator.Error!void {
        var c = e.first;
        while (c) |child| : (c = child.next) {
            if (child.kind == kind) try list.append(arena, child);
            try collect(arena, list, child, kind);
        }
    }

    /// `d_process_from_os_id`.
    pub fn processFromOsId(s: *const Store, os_id: u64) ?*Entity {
        var c = s.root.first;
        while (c) |e| : (c = e.next) {
            if (e.kind == .process and e.os_id == os_id) return e;
        }
        return null;
    }

    /// `d_thread_from_os_id`, of a debuggee: a crash dump's may have the
    /// same ID.
    pub fn threadFromOsId(s: *const Store, os_id: u64) ?*Entity {
        var c = s.root.first;
        while (c) |p| : (c = p.next) {
            if (p.kind != .process or types.isDump(p.handle)) continue;
            var t = p.first;
            while (t) |th| : (t = th.next) {
                if (th.kind == .thread and th.os_id == os_id) return th;
            }
        }
        return null;
    }

    /// `d_entity_store_apply_events`.
    pub fn applyEvents(s: *Store, events: []const Event) Allocator.Error!void {
        for (events) |ev| try s.applyEvent(ev);
    }

    fn applyEvent(s: *Store, ev: Event) Allocator.Error!void {
        switch (ev.kind) {
            .new_proc => {
                const p = try s.alloc(s.root, .process, ev.arch, ev.entity, ev.os_id);
                p.src_msg_id = ev.msg_id;
                try s.equipString(p, ev.string);
            },
            .end_proc => {
                const p = s.fromHandle(ev.entity) orelse return;
                const os_id = p.os_id;
                s.release(p);
                var c = s.root.first;
                while (c) |e| {
                    c = e.next;
                    if (e.os_id == os_id and (e.kind == .entry_point or e.kind == .launch_msg_id)) s.release(e);
                }
            },
            .new_thread => {
                const p = s.fromHandle(ev.parent) orelse return;
                const t = try s.alloc(p, .thread, ev.arch, ev.entity, ev.os_id);
                if (p.childFromKind(.thread) == t) try s.equipString(t, "main_thread");
                var c = p.first;
                while (c) |e| {
                    c = e.next;
                    if (e.kind == .pending_thread_name and e.os_id == ev.os_id) {
                        try s.equipString(t, e.string);
                        s.release(e);
                        break;
                    }
                }
                c = p.first;
                while (c) |e| {
                    c = e.next;
                    if (e.kind == .pending_thread_color and e.os_id == ev.os_id) {
                        t.rgba = e.rgba;
                        s.release(e);
                        break;
                    }
                }
                t.stack_base = ev.stack_base;
                t.tls_root_vaddr = ev.tls_root;
            },
            .end_thread, .end_module => if (s.fromHandle(ev.entity)) |e| s.release(e),
            .thread_name => {
                const t = if (ev.os_id == 0) s.fromHandle(ev.entity) else s.threadFromOsId(ev.os_id);
                if (t) |th| {
                    try s.equipString(th, ev.string);
                } else if (s.fromHandle(ev.parent)) |p| {
                    const pending = try s.alloc(p, .pending_thread_name, .null, .zero, ev.os_id);
                    try s.equipString(pending, ev.string);
                }
            },
            .thread_color => {
                const t = if (ev.os_id == 0) s.fromHandle(ev.entity) else s.threadFromOsId(ev.os_id);
                if (t) |th| {
                    th.rgba = ev.rgba;
                } else if (s.fromHandle(ev.parent)) |p| {
                    const pending = try s.alloc(p, .pending_thread_color, .null, .zero, ev.os_id);
                    pending.rgba = ev.rgba;
                }
            },
            .thread_frozen => if (s.fromHandle(ev.entity)) |t| {
                t.is_frozen = true;
            },
            .thread_thawed => if (s.fromHandle(ev.entity)) |t| {
                t.is_frozen = false;
            },
            .new_module => {
                const p = s.fromHandle(ev.parent) orelse return;
                const m = try s.alloc(p, .module, ev.arch, ev.entity, ev.vaddr_rng.min);
                try s.equipString(m, ev.string);
                m.timestamp = ev.timestamp;
                m.vaddr_range = ev.vaddr_rng;
                m.tls_index = ev.tls_index;
                m.tls_offset = ev.tls_offset;
                if (p.childFromKind(.module) == m and p.string.len == 0) try s.equipString(p, ev.string);
            },
            .module_debug_info_path_change => {
                const m = s.fromHandle(ev.entity) orelse return;
                const path = m.childFromKind(.debug_info_path) orelse try s.alloc(m, .debug_info_path, .null, .zero, 0);
                try s.equipString(path, ev.string);
                path.timestamp = ev.timestamp;
            },
            .set_breakpoint => {
                const p = s.fromHandle(ev.parent) orelse return;
                const bp = try s.alloc(p, .breakpoint, .null, .zero, 0);
                bp.vaddr_range = ev.vaddr_rng;
                bp.bp_flags = ev.bp_flags;
            },
            .unset_breakpoint => {
                const p = s.fromHandle(ev.parent) orelse return;
                var c = p.first;
                while (c) |e| : (c = e.next) {
                    if (e.kind == .breakpoint and e.vaddr_range.min == ev.vaddr_rng.min and e.vaddr_range.max == ev.vaddr_rng.max and @as(u32, @bitCast(e.bp_flags)) == @as(u32, @bitCast(ev.bp_flags))) {
                        s.release(e);
                        break;
                    }
                }
            },
            .set_vaddr_range_note => {
                const p = s.fromHandle(ev.parent) orelse return;
                const note = try s.alloc(p, .address_range_annotation, .null, .zero, 0);
                note.vaddr_range = ev.vaddr_rng;
                try s.equipString(note, ev.string);
            },
            else => {},
        }
    }
};
