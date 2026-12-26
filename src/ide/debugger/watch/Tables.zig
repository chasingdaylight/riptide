//! What the watch tables keep between frames: the evaluator, each tab's
//! expansion state (`EV_View`), which a tab's state cannot hold since it
//! owns memory, and the value hover's.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const Evaluator = @import("../Evaluator.zig");
const Hover = @import("../hover/Hover.zig");
const Offers = @import("../Offers.zig");

const Allocator = std.mem.Allocator;
const View = eval.viz.View;

const Tables = @This();

gpa: Allocator,
evaluator: Evaluator,
/// The agents' tools' own (#462), made for each call, so that a call
/// leaves the views' scope as it was.
agent: Evaluator,
/// Each table's expansions, by its tab's ID.
views: std.AutoHashMapUnmanaged(u64, *View) = .empty,
/// The value hover (#258).
hover: Hover,
/// The names offered while an expression is typed (#873).
offers: Offers,

pub fn init(gpa: Allocator) Tables {
    return .{ .gpa = gpa, .evaluator = .init(gpa), .agent = .init(gpa), .hover = .init(gpa), .offers = .init(gpa) };
}

pub fn deinit(self: *Tables) void {
    var it = self.views.valueIterator();
    while (it.next()) |v| {
        v.*.deinit();
        self.gpa.destroy(v.*);
    }
    self.views.deinit(self.gpa);
    self.offers.deinit();
    self.hover.deinit();
    self.evaluator.deinit();
    self.agent.deinit();
}

/// Forgets what the evaluators hold, which points at the evaluator's
/// functions and nil objects; the next `scope` makes it again.
pub fn forget(self: *Tables) void {
    for ([_]*Evaluator{ &self.evaluator, &self.agent }) |e| {
        e.deinit();
        e.* = .init(self.gpa);
    }
}

/// The expansions of tab `id`, made empty the first time.
pub fn view(self: *Tables, id: u64) Allocator.Error!*View {
    const got = try self.views.getOrPut(self.gpa, id);
    if (!got.found_existing) {
        errdefer _ = self.views.remove(id);
        const v = try self.gpa.create(View);
        v.* = .init(self.gpa);
        got.value_ptr.* = v;
    }
    return got.value_ptr.*;
}

/// The expansions of tab `id` made empty.
pub fn resetView(self: *Tables, id: u64) void {
    const kv = self.views.fetchRemove(id) orelse return;
    kv.value.deinit();
    self.gpa.destroy(kv.value);
}
