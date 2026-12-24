//! What a debug adapter says of the stopped thread's selected frame, as
//! the watch tables read it: its variables, by scope and with their
//! children as they come, and the project's watch expressions evaluated
//! there. Each value is an entry, by its index, kept until the next stop
//! or frame; the views ask for the children not yet had (`want`), which
//! the session asks the adapter for.

const std = @import("std");
const dap = @import("rstd").dap;

const Allocator = std.mem.Allocator;

const Values = @This();

pub const Id = u32;

pub const Entry = struct {
    /// A variable's name, or a watch's expression.
    name: []const u8,
    value: []const u8 = "",
    type: []const u8 = "",
    /// The adapter's reference of its children; 0 for none.
    ref: i64 = 0,
    /// The adapter's reference of what it is a child of; 0 for none.
    container: i64 = 0,
    /// An expression the adapter takes for it; empty for none.
    expr: []const u8 = "",
    /// Where it is in memory, as the adapter writes it; empty for not said.
    memory: []const u8 = "",
    /// Its children once had.
    children: ?[]const Id = null,
    /// `value` says why it has none.
    failed: bool = false,
    /// It waits for the adapter.
    pending: bool = false,

    /// The number its value begins with.
    pub fn number(self: *const Entry) ?u64 {
        const end = std.mem.findAny(u8, self.value, " \t") orelse self.value.len;
        return dap.types.address(self.value[0..end]);
    }

    /// Where its bytes are: the address its value begins with, else where
    /// the adapter says it is in memory, which for a pointer is what it points
    /// to with gdb but the pointer itself with lldb-dap.
    pub fn address(self: *const Entry) ?u64 {
        if (std.ascii.startsWithIgnoreCase(self.value, "0x")) if (self.number()) |v| return v;
        return dap.types.address(self.memory);
    }
};

pub const Watch = struct { text: []const u8, id: Id };

/// An entry as of a generation: one asked for before a reset is not it.
pub const Ref = struct { id: Id, gen: u32 };

/// A scope listed: its entry, and whether it holds registers.
pub const Scope = struct { id: Id, registers: bool };

arena: std.heap.ArenaAllocator,
/// Counts the resets.
gen: u32 = 0,
entries: std.ArrayList(Entry) = .empty,
/// The locals and arguments, and the registers, where the adapter has
/// them; null until its scopes are had.
locals: ?[]const Id = null,
registers: ?[]const Id = null,
watches: std.ArrayList(Watch) = .empty,
scopes: std.ArrayList(Scope) = .empty,
/// What the mouse rested on, evaluated.
hovers: std.ArrayList(Watch) = .empty,
/// Whether the adapter sets a child's value, and an expression's.
set_variable: bool = false,
set_expression: bool = false,
/// The entries whose children the views asked for, not yet asked of the
/// adapter.
wanted: std.ArrayList(Id) = .empty,

pub fn init(gpa: Allocator) Values {
    return .{ .arena = .init(gpa) };
}

pub fn deinit(self: *Values) void {
    self.arena.deinit();
}

/// Nothing had: a new stop, or another frame.
pub fn reset(self: *Values) void {
    _ = self.arena.reset(.retain_capacity);
    self.* = .{ .arena = self.arena, .gen = self.gen +% 1, .set_variable = self.set_variable, .set_expression = self.set_expression };
}

pub fn allocator(self: *Values) Allocator {
    return self.arena.allocator();
}

/// A new entry, its strings copied.
pub fn add(self: *Values, e: Entry) Allocator.Error!Id {
    const a = self.arena.allocator();
    var copy = e;
    copy.name = try a.dupe(u8, e.name);
    copy.value = try a.dupe(u8, e.value);
    copy.type = try a.dupe(u8, e.type);
    copy.expr = try a.dupe(u8, e.expr);
    copy.memory = try a.dupe(u8, e.memory);
    const id: Id = @intCast(self.entries.items.len);
    try self.entries.append(a, copy);
    return id;
}

pub fn get(self: *const Values, id: Id) ?*const Entry {
    return if (id < self.entries.items.len) &self.entries.items[id] else null;
}

/// `id` as of now.
pub fn ref(self: *const Values, id: Id) Ref {
    return .{ .id = id, .gen = self.gen };
}

/// The entry `r` names, if it is of this generation.
pub fn live(self: *Values, r: Ref) ?*Entry {
    if (r.gen != self.gen or r.id >= self.entries.items.len) return null;
    return &self.entries.items[r.id];
}

/// Whether the adapter can be asked to give `e` another value.
pub fn canSet(self: *const Values, e: *const Entry) bool {
    if (e.pending or e.failed) return false;
    return (self.set_variable and e.container != 0) or (self.set_expression and e.expr.len != 0);
}

/// The children of `id`: what is had, asked for where they are not.
pub fn childrenOf(self: *Values, id: Id) Allocator.Error![]const Id {
    if (id >= self.entries.items.len) return &.{};
    const e = &self.entries.items[id];
    if (e.children) |c| return c;
    if (e.ref != 0 and !e.pending) {
        e.pending = true;
        try self.wanted.append(self.arena.allocator(), id);
    }
    return &.{};
}

/// The children of `id` had.
pub fn setChildren(self: *Values, id: Id, children: []const Id) Allocator.Error!void {
    if (id >= self.entries.items.len) return;
    const e = &self.entries.items[id];
    e.children = try self.arena.allocator().dupe(Id, children);
    e.pending = false;
}

/// The watch of `text`, if one was made.
pub fn watch(self: *const Values, text: []const u8) ?Id {
    for (self.watches.items) |w| if (std.mem.eql(u8, w.text, text)) return w.id;
    return null;
}

/// A watch of `text`, waiting for its value.
pub fn addWatch(self: *Values, text: []const u8) Allocator.Error!Id {
    const id = try self.add(.{ .name = text, .expr = text, .pending = true });
    try self.watches.append(self.arena.allocator(), .{ .text = self.entries.items[id].name, .id = id });
    return id;
}

/// The hover of `text`, if one was made.
pub fn hover(self: *const Values, text: []const u8) ?Id {
    for (self.hovers.items) |w| if (std.mem.eql(u8, w.text, text)) return w.id;
    return null;
}

/// A hover of `text`: `id`, or one waiting for its value.
pub fn addHover(self: *Values, text: []const u8, id: ?Id) Allocator.Error!Id {
    const a = self.arena.allocator();
    const at = id orelse try self.add(.{ .name = text, .expr = text, .pending = true });
    try self.hovers.append(a, .{ .text = try a.dupe(u8, text), .id = at });
    return at;
}

/// Whether anything waits for the adapter.
pub fn waiting(self: *const Values) bool {
    if (self.locals == null) return true;
    for (self.entries.items) |e| if (e.pending) return true;
    return false;
}

test {
    _ = @import("_test/Values.zig");
}
