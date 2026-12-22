//! The history of places gone to, for `go_back` and `go_forward` (Alt+Left
//! and Alt+Right, the RAD Debugger's names and keys; its commands record
//! panels and tabs, and do nothing at d33d0a49). Each place a command goes
//! to (`find_code_location`, a definition, a problem) is recorded after the
//! place of the text tab it was gone to from, as Visual Studio records
//! them; going back first records where the cursor is now.

const std = @import("std");
const problems = @import("problems.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;

/// The places kept, the oldest dropped first.
pub const max_places = 64;

/// A file's line and column, 1-based, the column in bytes.
pub const Place = struct { path: []const u8, line: u32, column: u32 };

pub const History = struct {
    gpa: Allocator,
    places: std.ArrayList(Place) = .empty,
    /// The place that is now, in `places`.
    index: usize = 0,

    pub fn init(gpa: Allocator) History {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *History) void {
        for (self.places.items) |p| self.gpa.free(p.path);
        self.places.deinit(self.gpa);
    }

    pub fn canGoBack(self: *const History) bool {
        return self.index > 0 and self.index < self.places.items.len;
    }

    pub fn canGoForward(self: *const History) bool {
        return self.index + 1 < self.places.items.len;
    }

    /// Records going from `from`, if known, to `to`: the places after the
    /// one that is now are dropped.
    pub fn record(self: *History, from: ?Place, to: Place) Allocator.Error!void {
        if (self.places.items.len != 0) {
            for (self.places.items[self.index + 1 ..]) |p| self.gpa.free(p.path);
            self.places.shrinkRetainingCapacity(self.index + 1);
        }
        if (from) |f| try self.setNow(f);
        try self.append(to);
        self.index = self.places.items.len - 1;
    }

    /// Makes `p` the place that is now, in place of the one recorded.
    pub fn setNow(self: *History, p: Place) Allocator.Error!void {
        const items = self.places.items;
        if (items.len != 0 and self.index < items.len) {
            const own = try self.gpa.dupe(u8, p.path);
            self.gpa.free(items[self.index].path);
            items[self.index] = .{ .path = own, .line = p.line, .column = p.column };
        } else {
            try self.append(p);
            self.index = self.places.items.len - 1;
        }
    }

    fn append(self: *History, p: Place) Allocator.Error!void {
        const items = self.places.items;
        if (items.len != 0 and same(items[items.len - 1], p)) return;
        try self.places.ensureUnusedCapacity(self.gpa, 1);
        const own = try self.gpa.dupe(u8, p.path);
        self.places.appendAssumeCapacity(.{ .path = own, .line = p.line, .column = p.column });
        if (self.places.items.len > max_places) {
            self.gpa.free(self.places.orderedRemove(0).path);
            self.index -|= 1;
        }
    }
};

/// The same file and line: a step that went nowhere new.
fn same(a: Place, b: Place) bool {
    return a.line == b.line and std.mem.eql(u8, a.path, b.path);
}

/// The place of the cursor of the focused text tab, or of the selected
/// one of the panel that last showed a text tab with the focus.
pub fn here(fr: *Frame) ?Place {
    const t = (if (fr.tree.focused.selected_tab) |t| fr.textTab(t.id) else null) orelse t: {
        const p = fr.tree.panelFromId(fr.last_text_panel) orelse return null;
        const sel = p.selected_tab orelse return null;
        break :t fr.textTab(sel.id) orelse return null;
    };
    const d = fr.documents.find(t.expr) orelse return null;
    const pt = d.buf.pointOf(d.buf.primarySelection().cursor);
    return .{ .path = d.path, .line = @intCast(pt.row + 1), .column = @intCast(pt.column + 1) };
}

/// Goes one place back, or forward; the status bar says when there is none.
pub fn step(fr: *Frame, back: bool, arena: Allocator) Allocator.Error!void {
    const h = &fr.history;
    if (if (back) !h.canGoBack() else !h.canGoForward()) return fr.setStatus(if (back) "Nothing to go back to" else "Nothing to go forward to");
    if (here(fr)) |p| try h.setNow(p);
    if (back) h.index -= 1 else h.index += 1;
    const p = h.places.items[h.index];
    try problems.show(fr, try arena.dupe(u8, p.path), p.line, p.column, arena);
}
