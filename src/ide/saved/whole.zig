//! All that a frame keeps, written for the interface's next code (#787):
//! a text for each part, and what runs, handed over by number
//! (`running.zig`). It is read whole or not at all: a part that cannot be
//! read keeps the old frame, whose texts not saved are never lost for it.

const std = @import("std");
const documents = @import("../documents.zig");
const frame_form = @import("frame.zig");
const panels = @import("../../ui/panels/__root__.zig");

const tabs = @import("tabs.zig");
const texts = @import("texts.zig");
const written = @import("written.zig");
const Frame = @import("../Frame.zig");
const Places = @import("places.zig");
const Running = @import("running.zig");

const Allocator = std.mem.Allocator;

/// The parts, in the order they are read; the user's file's text comes
/// before them all, as the frame is made with it. The names are the status
/// bar's too.
const names = struct {
    const settings = "settings";
    const panel_tree = "panels";
    const docs = "texts";
    const checks = "sums of the texts";
    const designs = "forms";
    const views = "tabs";
    const frame = "frame";
    const places = "problems and breakpoints";
    /// Of what runs, by its fields' names.
    const run = struct {
        const terminals = "terminals";
        const servers = "language servers";
        const project = "build that runs";
        const agents = "agents' servers";
        const acp = "agents' sessions";
        const debugger = "debugger";
        const session = "session kept";
    };
};

pub const Part = struct { name: []const u8 = "", text: [:0]const u8 = "" };

pub const Whole = struct {
    parts: []const Part = &.{},
    handles: Running.Handles = .{},

    /// The user's file's text, for `Frame.init`.
    pub fn settings(self: *const Whole) ?[]const u8 {
        return self.text(names.settings);
    }

    fn text(self: *const Whole, name: []const u8) ?[:0]const u8 {
        for (self.parts) |p| if (std.mem.eql(u8, p.name, name)) return p.text;
        return null;
    }
};

pub const WriteError = Allocator.Error || error{
    /// A form open has nothing that it can be made from again.
    NotWritten,
};

pub const Error = Allocator.Error || error{
    /// A part is not there or cannot be read, or the text of a file is not
    /// what it was.
    BadSaved,
};

/// What each text is after it is made: its length and hash, and whether it
/// has changes not saved.
pub const Check = struct { path: []const u8 = "", len: u64 = 0, hash: u64 = 0, changed: bool = false };
pub const Checks = struct { list: []const Check = &.{} };

/// Writes `fr` in `arena`, with nothing of it changed; only when
/// `settled.waitsUntil` has nothing to wait for.
pub fn write(arena: Allocator, fr: *const Frame) WriteError!Whole {
    var giver: Running.Giver = .{ .arena = arena };
    const run: Running = try .take(fr, &giver);
    const designs = try texts.takeDesigns(arena, &fr.designs);
    var open: usize = 0;
    for (fr.designs.list.items) |e| open += @intFromBool(e.design() != null);
    if (designs.list.len != open) return error.NotWritten;
    const user = try fr.userText(arena);
    var parts: std.ArrayList(Part) = .empty;
    try parts.appendSlice(arena, &.{
        .{ .name = names.settings, .text = try arena.dupeSentinel(u8, user, 0) },
        .{ .name = names.panel_tree, .text = try written.write(arena, try panels.Saved.take(arena, fr.tree)) },
        .{ .name = names.docs, .text = try written.write(arena, try texts.takeDocuments(arena, &fr.documents)) },
        .{ .name = names.checks, .text = try written.write(arena, try takeChecks(arena, &fr.documents)) },
        .{ .name = names.designs, .text = try written.write(arena, designs) },
        .{ .name = names.views, .text = try written.write(arena, try tabs.take(arena, fr.tree, &fr.panel_frame.states)) },
        .{ .name = names.frame, .text = try written.write(arena, try frame_form.take(arena, fr)) },
        .{ .name = names.places, .text = try written.write(arena, try Places.take(arena, fr)) },
    });
    inline for (@typeInfo(Running).@"struct".field_names) |name| {
        try parts.append(arena, .{ .name = @field(names.run, name), .text = try written.write(arena, @field(run, name)) });
    }
    return .{ .parts = parts.items, .handles = giver.handles() };
}

/// Fills `fr`, a new frame made with `whole.settings()`, before its first
/// build. `at` names the part that failed. Where this fails, `letGo` of
/// `running.zig` comes before the frame ends.
pub fn put(whole: *const Whole, io: std.Io, fr: *Frame, at: *[]const u8) Error!void {
    var arena_state: std.heap.ArenaAllocator = .init(fr.panel_frame.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const tree = try read(panels.Saved, arena, whole, names.panel_tree, at);
    const made = tree.make(fr.tree.gpa) catch |err| return bad(err);
    fr.tree.deinit();
    fr.tree.* = made;

    const docs = try read(texts.Documents, arena, whole, names.docs, at);
    if ((try texts.makeDocuments(arena, &docs, &fr.documents)).len != 0) return error.BadSaved;
    try check(&try read(Checks, arena, whole, names.checks, at), &fr.documents, arena);
    const designs = try read(texts.Designs, arena, whole, names.designs, at);
    if ((try texts.makeDesigns(arena, &designs, &fr.designs)).len != 0) return error.BadSaved;

    const views = try read(tabs.Tabs, arena, whole, names.views, at);
    try tabs.make(&views, fr.tree, &fr.panel_frame.states);
    const data = try read(frame_form, arena, whole, names.frame, at);
    data.put(fr, io) catch |err| return bad(err);
    const places = try read(Places, arena, whole, names.places, at);
    places.put(fr) catch |err| return bad(err);
    var run: Running = .{};
    inline for (@typeInfo(Running).@"struct".field_names) |name| {
        @field(run, name) = try read(@FieldType(Running, name), arena, whole, @field(names.run, name), at);
    }
    at.* = "programs that run";
    try run.put(arena, io, &whole.handles, fr);
    try data.putProblem(fr);
}

fn read(comptime T: type, arena: Allocator, whole: *const Whole, name: []const u8, at: *[]const u8) Error!T {
    at.* = name;
    return written.read(T, arena, whole.text(name) orelse return error.BadSaved) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Unreadable => error.BadSaved,
    };
}

fn bad(err: anyerror) Error {
    return if (err == error.OutOfMemory) error.OutOfMemory else error.BadSaved;
}

fn takeChecks(arena: Allocator, docs: *const documents.Documents) Allocator.Error!Checks {
    const list = try arena.alloc(Check, docs.list.items.len);
    for (docs.list.items, list) |d, *to| {
        const bytes = try d.buf.slice(arena, .{ .min = 0, .max = d.buf.len() });
        to.* = .{ .path = d.path, .len = bytes.len, .hash = std.hash.Wyhash.hash(0, bytes), .changed = d.buf.isModified() };
    }
    return .{ .list = list };
}

/// `error.BadSaved` where a text is not the one that was written.
fn check(checks: *const Checks, docs: *const documents.Documents, arena: Allocator) Error!void {
    const now = try takeChecks(arena, docs);
    if (now.list.len != checks.list.len) return error.BadSaved;
    for (now.list, checks.list) |a, b| {
        if (!std.mem.eql(u8, a.path, b.path) or a.len != b.len or a.hash != b.hash or a.changed != b.changed) return error.BadSaved;
    }
}
