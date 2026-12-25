//! A design as plain data, for the interface's next code to make it from
//! again (#786; `docs/design.md`, "The written form of the state"): its
//! undo tree, what is selected, the pages shown and the tool. The form
//! itself is in its files' texts, whose undo trees are written with them
//! (rstd's `text.Saved`), and is read from them again. What is being asked
//! about it is not kept, nor a drag, whose end the caller waits for.
//! Every field has a default, for a form written before the field was there.

const std = @import("std");
const text = @import("rstd").text;

const Design = @import("Design.zig");
const Session = @import("Session.zig");
const Steps = @import("Steps.zig");
const kinds = @import("../form/kinds.zig");

const Allocator = std.mem.Allocator;

const Saved = @This();

/// `Steps.Step`.
pub const Step = struct {
    parent: u32 = 0,
    last_child: u32 = 0,
    files: [2]u64 = .{ 0, 0 },
    before: []const usize = &.{},
    after: []const usize = &.{},
};

/// The page shown of the tab control at `control`; a control's ID is
/// another one once the form is read again.
pub const Page = struct { control: usize = 0, page: u16 = 1 };

/// The form's source file.
file: []const u8 = "",
steps: []const Step = &.{},
root_child: u32 = 0,
/// Each file's state when the form was opened.
opened: [2]u64 = .{ 0, 0 },
/// The texts the form was last read from, while the files' own give none.
last_read: ?[2][]const u8 = null,
selection: []const usize = &.{},
pages: []const Page = &.{},
tool: ?kinds.Kind = null,
tab_order: bool = false,
tab_next: usize = 0,

pub const Error = Allocator.Error || error{
    /// The texts give no form, or the steps are not of their histories.
    BadSaved,
};

/// `design`, tied to its files, as data in `arena`; null for one without
/// files. Its strings are the design's own.
pub fn take(arena: Allocator, design: *const Design) Allocator.Error!?Saved {
    const s = &design.session;
    const link = if (s.link) |*l| l else return null;
    const steps = try arena.alloc(Step, link.steps.steps.items.len);
    for (link.steps.steps.items, steps) |from, *to| to.* = .{
        .parent = from.parent,
        .last_child = from.last_child,
        .files = from.files,
        .before = from.before,
        .after = from.after,
    };
    var pages: std.ArrayList(Page) = .empty;
    for (s.controls.items, 0..) |c, i| {
        if (s.shown_pages.get(c.id)) |page| try pages.append(arena, .{ .control = i, .page = page });
    }
    return .{
        .file = design.sourcePath(),
        .steps = steps,
        .root_child = link.steps.root_child,
        .opened = link.steps.opened,
        .last_read = if (link.broken != null) link.base.texts else null,
        .selection = s.selection.items.items,
        .pages = pages.items,
        .tool = design.tool,
        .tab_order = design.tab_order,
        .tab_next = design.tab_next,
    };
}

/// The design `self` stands for, tied to `buffers`, its files' texts made
/// from theirs (`Layout.Part`'s order), which must stay while it does.
pub fn make(self: *const Saved, gpa: Allocator, buffers: Steps.Buffers) Error!Design {
    if (!self.fits(buffers)) return error.BadSaved;
    var design = try self.open(gpa, buffers);
    errdefer design.deinit();
    const s = &design.session;
    const link = if (s.link) |*l| l else return error.BadSaved;
    link.steps.opened = self.opened;
    for (self.steps) |step| _ = try link.steps.add(gpa, step.parent, step.files, step.before, step.after);
    // `add` makes each the last child of its parent
    for (self.steps, link.steps.steps.items) |from, *to| to.last_child = from.last_child;
    link.steps.root_child = self.root_child;
    for (self.pages) |p| {
        if (p.control < s.controls.items.len) try s.shown_pages.put(gpa, s.controls.items[p.control].id, p.page);
    }
    try s.select(self.selection);
    design.tool = self.tool;
    design.tab_order = self.tab_order;
    design.tab_next = self.tab_next;
    return design;
}

/// The design of the form in the texts of `buffers`, or in those last read
/// where these give none, which it then says.
fn open(self: *const Saved, gpa: Allocator, buffers: Steps.Buffers) Error!Design {
    const texts = self.last_read orelse return openFile(gpa, self.file, buffers);
    var read: [2]?text.Buffer = .{ null, null };
    defer for (&read) |*r| if (r.*) |*b| b.deinit();
    var from: Steps.Buffers = .{ null, null };
    for (buffers, texts, &read, &from) |buf, t, *r, *f| {
        if (buf == null) continue;
        r.* = try .initText(gpa, t);
        f.* = if (r.*) |*b| b else null;
    }
    var design = try openFile(gpa, self.file, from);
    errdefer design.deinit();
    const link = if (design.session.link) |*l| l else return error.BadSaved;
    link.buffers = buffers;
    if (try link.reread()) try design.session.reload(&link.base.form);
    return design;
}

fn openFile(gpa: Allocator, file: []const u8, buffers: Steps.Buffers) Error!Design {
    switch (try Design.open(gpa, file, buffers)) {
        .design => |d| return d,
        .failed => |why| {
            gpa.free(why);
            return error.BadSaved;
        },
    }
}

/// Whether the steps are a tree, each step's file steps in its file's history.
fn fits(self: *const Saved, buffers: Steps.Buffers) bool {
    if (!self.isChild(self.root_child, 0) or !inHistories(self.opened, buffers)) return false;
    for (self.steps, 1..) |s, n| {
        if (s.parent >= n or !self.isChild(s.last_child, n) or !inHistories(s.files, buffers)) return false;
    }
    return true;
}

/// Whether redo may go to `child` from state `parent`: to none, or to a
/// step made from it.
fn isChild(self: *const Saved, child: u32, parent: usize) bool {
    if (child == 0) return true;
    return child <= self.steps.len and self.steps[child - 1].parent == parent;
}

fn inHistories(files: [2]u64, buffers: Steps.Buffers) bool {
    for (files, buffers) |seq, buf| if (seq > if (buf) |b| b.history.last() else 0) return false;
    return true;
}
