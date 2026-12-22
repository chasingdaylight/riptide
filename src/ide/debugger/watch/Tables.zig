//! What the watch tables keep between frames: the evaluator, and each
//! tab's expansion state (`EV_View`), which a tab's state cannot hold since
//! it owns memory.

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const Evaluator = @import("../Evaluator.zig");

const Allocator = std.mem.Allocator;
const View = eval.viz.View;

const Tables = @This();

gpa: Allocator,
evaluator: Evaluator,
/// Each table's expansions, by its tab's ID.
views: std.AutoHashMapUnmanaged(u64, *View) = .empty,

pub fn init(gpa: Allocator) Tables {
    return .{ .gpa = gpa, .evaluator = .init(gpa) };
}

pub fn deinit(self: *Tables) void {
    var it = self.views.valueIterator();
    while (it.next()) |v| {
        v.*.deinit();
        self.gpa.destroy(v.*);
    }
    self.views.deinit(self.gpa);
    self.evaluator.deinit();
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
