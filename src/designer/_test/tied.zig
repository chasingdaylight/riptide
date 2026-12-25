//! For the tests: a session tied to text buffers that hold a form, as the
//! designer's is to its files' documents, so that its changes are undone.

const std = @import("std");
const text = @import("rstd").text;

const Design = @import("../Design.zig");
const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const files = @import("../../code/files.zig");
const syntax = @import("../../code/syntax.zig");

pub const Tied = struct {
    buffers: [2]text.Buffer,
    session: Session,

    /// A session on `form`, written into the template of a form's files of
    /// `language`; `self` must not move afterward.
    pub fn init(self: *Tied, gpa: std.mem.Allocator, language: syntax.Language, form: *const Form) !void {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        try self.initTexts(gpa, language, try textsOf(arena.allocator(), language, form));
    }

    /// A session on the form in `texts`; `self` must not move afterward.
    pub fn initTexts(self: *Tied, gpa: std.mem.Allocator, language: syntax.Language, texts: [2][]const u8) !void {
        self.buffers = .{ try .initText(gpa, texts[0]), try .initText(gpa, texts[1]) };
        errdefer for (&self.buffers) |*b| b.deinit();
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const header: ?*text.Buffer = if (language == .c) &self.buffers[1] else null;
        self.session = switch (try Session.initTied(gpa, arena.allocator(), language, .{ &self.buffers[0], header })) {
            .session => |s| s,
            .failed => return error.Unreadable,
        };
    }

    pub fn deinit(self: *Tied) void {
        self.session.deinit();
        for (&self.buffers) |*b| b.deinit();
    }

    /// Notes the texts as saved.
    pub fn markSaved(self: *Tied) void {
        for (&self.buffers) |*b| b.markSaved();
    }

    /// The text of file `part`, in `gpa`.
    pub fn textOf(self: *const Tied, gpa: std.mem.Allocator, part: usize) ![]u8 {
        const b = &self.buffers[part];
        return b.slice(gpa, .{ .min = 0, .max = b.len() });
    }
};

/// A design on `form` in a Zig form's file, tied to a text buffer as
/// `Tied`'s session is.
pub const TiedDesign = struct {
    buf: text.Buffer,
    design: Design,

    /// `self` must not move afterward.
    pub fn init(self: *TiedDesign, gpa: std.mem.Allocator, form: *const Form) !void {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        self.buf = try .initText(gpa, (try textsOf(arena.allocator(), .zig, form))[0]);
        errdefer self.buf.deinit();
        self.design = switch (try Design.open(gpa, "t.form.zig", .{ &self.buf, null })) {
            .design => |d| d,
            .failed => |why| {
                gpa.free(why);
                return error.Unreadable;
            },
        };
    }

    pub fn deinit(self: *TiedDesign) void {
        self.design.deinit();
        self.buf.deinit();
    }
};

/// The texts of `form`'s files of `language`, named `t`, in `arena`.
fn textsOf(arena: std.mem.Allocator, language: syntax.Language, form: *const Form) ![2][]const u8 {
    const where = try files.paths(arena, if (language == .c) "t.form.c" else "t.form.zig");
    const fresh = try files.new(arena, &where);
    return (try files.update(arena, &fresh, form)).texts;
}
