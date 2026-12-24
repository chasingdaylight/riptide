//! The debugger's lines on their text as the files open are edited (#674):
//! a breakpoint stays on the text of its line, by a place in its file's
//! buffer (`text.Snapshot`), and moves as `problem_texts.zig` moves the
//! problems; its line in the project's file is that of the saved text, and
//! changes when the file is saved. A program was built from the texts as
//! they were then: they are kept, for the engine or the debug adapter to be
//! given a breakpoint's line in them, and for the lines they report to be
//! shown where they are now. RIPTIDE's own: the RAD Debugger edits no text.

const std = @import("std");
const text = @import("rstd").text;
const documents = @import("../documents.zig");
const project_mod = @import("../../project/__root__.zig");
const Frame = @import("../Frame.zig");
const Texts = @import("../problem_texts.zig").Texts;

const Allocator = std.mem.Allocator;
const Document = documents.Document;
const Snapshot = text.Snapshot;
const samePath = project_mod.CompileCommands.samePath;

/// A breakpoint's place: a byte of its line in `text`.
const Anchor = struct {
    id: u32,
    /// The document's (`Document.id`).
    doc: u64,
    text: Snapshot,
    offset: u64,
    /// The document's `saves` at which its line in the saved text was found.
    saves: u64,
    used: bool = true,
};

/// A document's text at its buffer's `version`.
const Now = struct { doc: u64, version: u64, text: Snapshot };

pub const Lines = struct {
    gpa: Allocator,
    anchors: std.ArrayList(Anchor) = .empty,
    /// Counts the anchors made; the last one's ID.
    made: u32 = 0,
    /// What the breakpoints were last moved for.
    key: u64 = 0,
    now: std.ArrayList(Now) = .empty,
    /// The texts the program was built from, as they were saved.
    built: Texts = .{},
    /// `built` was taken for the build that runs, not to be taken again at
    /// the launch.
    for_build: bool = false,

    pub fn init(gpa: Allocator) Lines {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Lines) void {
        for (self.anchors.items) |*x| x.text.deinit(self.gpa);
        self.anchors.deinit(self.gpa);
        for (self.now.items) |*n| n.text.deinit(self.gpa);
        self.now.deinit(self.gpa);
        self.built.deinit(self.gpa);
    }

    /// Moves the project's breakpoints to where their text is now, where the
    /// texts or the breakpoints changed since the last call, and writes the
    /// project's settings when a save moved one.
    pub fn follow(self: *Lines, fr: *Frame, arena: Allocator) Allocator.Error!void {
        const io = fr.io orelse return;
        const p = if (fr.projects.current) |*p| p else return;
        const bps = p.settings.debugging.breakpoints.items;
        if (self.key == keyOf(fr, bps)) return;
        self.dropClosed(fr);
        for (self.anchors.items) |*x| x.used = false;
        var moved = false;
        for (bps) |*b| {
            if (b.file.len == 0 or b.line == 0) continue;
            const x = self.anchorOf(b.anchor) orelse blk: {
                // its file was closed: what was not saved is gone
                if (b.anchor != 0 and b.file_line != 0) b.line = b.file_line;
                b.anchor = 0;
                const d = try docOf(fr, arena, try project_mod.debugging.absolute(arena, p.root, b.file)) orelse continue;
                const saved_line = b.file_line;
                const x = try self.anchor(d, b) orelse continue;
                if (saved_line == 0 and b.file_line != b.line) moved = true;
                break :blk x;
            };
            x.used = true;
            const d = docById(fr, x.doc) orelse continue;
            const now = try self.nowOf(d);
            const off = x.text.follow(&now, x.offset);
            b.line = lineNumber(d.buf.pointOf(off).row);
            if (x.saves == d.saves) continue;
            x.saves = d.saves;
            const line = savedLine(d, &now, off);
            if (line != b.file_line) moved = true;
            b.file_line = line;
        }
        self.dropUnused();
        self.key = keyOf(fr, bps);
        if (fr.debugger.active()) try self.built.addOpen(self.gpa, fr);
        if (moved) p.saveSettings(io) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // kept until they can be written, as a breakpoint put is
            error.CannotWrite => {},
        };
    }

    /// Takes the texts saved as those the program is built from.
    pub fn renew(self: *Lines, fr: *Frame) Allocator.Error!void {
        self.built.clear(self.gpa);
        try self.built.addOpen(self.gpa, fr);
    }

    /// `line` of the file `path` as it is now, in the text built.
    pub fn toBuilt(self: *Lines, fr: *Frame, path: []const u8, line: u32) Allocator.Error!u32 {
        return self.map(fr, path, line, .built);
    }

    /// `line` of the file `path` as it was built, in its text now.
    pub fn toNow(self: *Lines, fr: *Frame, path: []const u8, line: u32) Allocator.Error!u32 {
        return self.map(fr, path, line, .now);
    }

    fn map(self: *Lines, fr: *Frame, path: []const u8, line: u32, to: enum { built, now }) Allocator.Error!u32 {
        if (line == 0) return line;
        const e = for (self.built.list.items) |*e| {
            if (samePath(e.path, path)) break e;
        } else return line;
        const d = docById(fr, e.id) orelse return line;
        const now = try self.nowOf(d);
        return switch (to) {
            .built => mapLine(d, &now, &e.text, line),
            .now => mapLine(d, &e.text, &now, line),
        };
    }

    /// Ties `b` to its line's text in `d`: the saved text's where the line
    /// is the settings file's, else the text's now. Null where there is no
    /// such line.
    fn anchor(self: *Lines, d: *const Document, b: *project_mod.debugging.Breakpoint) Allocator.Error!?*Anchor {
        const now = try self.nowOf(d);
        const from = if (b.file_line != 0) savedOf(d) else &now;
        const offset = textOf(d, from, b.line) orelse return null;
        if (b.file_line == 0) b.file_line = savedLine(d, &now, offset);
        try self.anchors.ensureUnusedCapacity(self.gpa, 1);
        self.made += 1;
        self.anchors.appendAssumeCapacity(.{ .id = self.made, .doc = d.id, .text = try from.dupe(self.gpa), .offset = offset, .saves = d.saves });
        b.anchor = self.made;
        return &self.anchors.items[self.anchors.items.len - 1];
    }

    fn anchorOf(self: *Lines, id: u32) ?*Anchor {
        if (id == 0) return null;
        for (self.anchors.items) |*x| if (x.id == id) return x;
        return null;
    }

    /// `d`'s text now, kept until it changes.
    fn nowOf(self: *Lines, d: *const Document) Allocator.Error!Snapshot {
        for (self.now.items) |*n| if (n.doc == d.id) {
            if (n.version != d.buf.version) {
                const fresh: Snapshot = try .take(self.gpa, &d.buf);
                n.text.deinit(self.gpa);
                n.text = fresh;
                n.version = d.buf.version;
            }
            return n.text;
        };
        try self.now.ensureUnusedCapacity(self.gpa, 1);
        const fresh: Snapshot = try .take(self.gpa, &d.buf);
        self.now.appendAssumeCapacity(.{ .doc = d.id, .version = d.buf.version, .text = fresh });
        return fresh;
    }

    fn dropClosed(self: *Lines, fr: *const Frame) void {
        var i = self.anchors.items.len;
        while (i > 0) {
            i -= 1;
            if (docById(fr, self.anchors.items[i].doc) != null) continue;
            self.anchors.items[i].text.deinit(self.gpa);
            _ = self.anchors.swapRemove(i);
        }
        i = self.now.items.len;
        while (i > 0) {
            i -= 1;
            if (docById(fr, self.now.items[i].doc) != null) continue;
            self.now.items[i].text.deinit(self.gpa);
            _ = self.now.swapRemove(i);
        }
    }

    /// The anchors of breakpoints taken out.
    fn dropUnused(self: *Lines) void {
        var i = self.anchors.items.len;
        while (i > 0) {
            i -= 1;
            if (self.anchors.items[i].used) continue;
            self.anchors.items[i].text.deinit(self.gpa);
            _ = self.anchors.swapRemove(i);
        }
    }
};

/// Changes with the texts, which are open, and the breakpoints' places.
fn keyOf(fr: *const Frame, bps: []const project_mod.debugging.Breakpoint) u64 {
    var h: std.hash.Wyhash = .init(fr.documents.textsKey());
    h.update(std.mem.asBytes(&[_]u64{ bps.len, @intFromBool(fr.debugger.active()) }));
    for (bps) |b| {
        h.update(b.file);
        h.update(std.mem.asBytes(&[_]u32{ b.line, b.file_line, b.anchor }));
    }
    return h.final();
}

fn docById(fr: *const Frame, id: u64) ?*const Document {
    for (fr.documents.list.items) |d| if (d.id == id) return d;
    return null;
}

/// The document of the file at the absolute path `path`, if it is open.
fn docOf(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error!?*const Document {
    const io = fr.io orelse return null;
    for (fr.documents.list.items) |d| {
        if (samePath(try fr.projects.absolute(arena, io, d.path), path)) return d;
    }
    return null;
}

fn savedOf(d: *const Document) *const Snapshot {
    return if (d.saved) |*s| s else &d.opened;
}

/// The line of `d`'s saved text where the place `off` of its text now is.
fn savedLine(d: *const Document, now: *const Snapshot, off: u64) u32 {
    const saved = savedOf(d);
    return lineNumber(saved.rowOf(&d.buf, now.follow(saved, off)));
}

fn lineNumber(row: u64) u32 {
    return std.math.lossyCast(u32, row + 1);
}

/// `line` of `d`'s text `from`, in its text `to`; as it is where `from` has
/// no such line.
fn mapLine(d: *const Document, from: *const Snapshot, to: *const Snapshot, line: u32) u32 {
    const off = textOf(d, from, line) orelse return line;
    return lineNumber(to.rowOf(&d.buf, from.follow(to, off)));
}

/// The first place of `line` in `d`'s text `snap` that is no blank, or the
/// line's end: a line pushed down by Return at its text takes it along.
fn textOf(d: *const Document, snap: *const Snapshot, line: u32) ?u64 {
    const row = line - 1;
    var off = snap.offsetOf(&d.buf, .{ .row = row });
    if (snap.rowOf(&d.buf, off) != row) return null;
    while (snap.byteAt(&d.buf, off)) |c| : (off += 1) if (c != ' ' and c != '\t') break;
    return off;
}

test {
    _ = @import("_test/text_lines.zig");
}
