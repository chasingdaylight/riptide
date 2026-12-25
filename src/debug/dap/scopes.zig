//! The selected frame's scopes and variables as the views list them: the
//! locals are the variables of its scopes of locals and arguments (by the
//! adapter's hint, else by their names, else its first scope), the
//! registers those of its scope of registers; each scope's variables are
//! asked for, its own row kept out of sight. Scopes the adapter says are
//! expensive are not asked for. A watch's value is its evaluation's.

const std = @import("std");
const dap = @import("rstd").dap;
const Session = @import("Session.zig");
const Values = @import("Values.zig");

const Allocator = std.mem.Allocator;

pub const Kind = enum { locals, registers, other };

/// What a scope is, as the views list it.
pub fn kindOf(sc: dap.types.Scope) Kind {
    for ([_][]const u8{ "locals", "arguments" }) |h| if (std.mem.eql(u8, sc.hint, h)) return .locals;
    if (std.mem.eql(u8, sc.hint, "registers")) return .registers;
    if (sc.hint.len != 0) return .other;
    for ([_][]const u8{ "Locals", "Local", "Arguments", "Args" }) |n| if (std.ascii.eqlIgnoreCase(sc.name, n)) return .locals;
    if (std.ascii.eqlIgnoreCase(sc.name, "Registers")) return .registers;
    return .other;
}

/// The scopes of the selected frame: an entry of each that the views
/// list, its variables asked for.
pub fn got(s: *Session, list: []const dap.types.Scope) Allocator.Error!void {
    const v = &s.values;
    var kinds: std.ArrayList(Kind) = .empty;
    defer kinds.deinit(s.gpa);
    var any_locals = false;
    for (list) |sc| {
        const k = kindOf(sc);
        any_locals = any_locals or k == .locals;
        try kinds.append(s.gpa, k);
    }
    // where none is named so, the first scope that is not of registers
    if (!any_locals) for (kinds.items) |*k| if (k.* == .other) {
        k.* = .locals;
        break;
    };
    v.scopes.clearRetainingCapacity();
    for (list, kinds.items) |sc, k| {
        if (k == .other or sc.expensive) continue;
        const id = try v.add(.{ .name = sc.name, .ref = sc.variables });
        try v.scopes.append(v.allocator(), .{ .id = id, .registers = k == .registers });
        if (sc.variables == 0) {
            try v.setChildren(id, &.{});
        } else {
            v.entries.items[id].pending = true;
            try s.ask(.{ .children = v.ref(id) }, try s.adapter.client.variables(s.gpa, sc.variables));
        }
    }
    try settle(v);
}

/// The locals and registers, once each scope's variables are had.
fn settle(v: *Values) Allocator.Error!void {
    var locals: std.ArrayList(Values.Id) = .empty;
    var registers: std.ArrayList(Values.Id) = .empty;
    for (v.scopes.items) |sc| {
        const e = v.get(sc.id) orelse continue;
        const kids = e.children orelse return;
        try (if (sc.registers) &registers else &locals).appendSlice(v.allocator(), kids);
    }
    v.locals = locals.items;
    v.registers = registers.items;
}

/// The children of entry `id`, each an entry.
pub fn gotChildren(s: *Session, r: Values.Ref, list: []const dap.types.Variable) Allocator.Error!void {
    const v = &s.values;
    const container = (v.live(r) orelse return).ref;
    const id = r.id;
    const ids = try s.gpa.alloc(Values.Id, list.len);
    defer s.gpa.free(ids);
    for (list, ids) |x, *d| d.* = try v.add(.{ .name = x.name, .value = x.value, .type = x.type orelse "", .ref = x.variables, .container = container, .expr = x.evaluate_name orelse "", .memory = x.memory orelse "" });
    try v.setChildren(id, ids);
    if (v.locals == null) try settle(v);
}

/// Watch or hover `id`'s value.
pub fn gotWatch(s: *Session, r: Values.Ref, e: dap.types.Evaluated) Allocator.Error!void {
    const v = &s.values;
    const entry = v.live(r) orelse return;
    const a = v.allocator();
    entry.value = try a.dupe(u8, e.result);
    entry.type = try a.dupe(u8, e.type orelse "");
    entry.ref = e.variables;
    entry.memory = try a.dupe(u8, e.memory orelse "");
    entry.pending = false;
}

/// Watch or hover `id` could not be evaluated: why.
pub fn failedWatch(s: *Session, r: Values.Ref, message: []const u8) Allocator.Error!void {
    const v = &s.values;
    const entry = v.live(r) orelse return;
    entry.value = try v.allocator().dupe(u8, message);
    entry.failed = true;
    entry.pending = false;
}
