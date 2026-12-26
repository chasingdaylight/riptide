//! Tests: the open texts and forms written as text and read into new ones:
//! nothing is left of the old, and the new have their undo trees, what was
//! saved and the ties between a form and its files; what cannot be made is
//! named, and the rest is made; a text of another build is read.

const std = @import("std");
const text = @import("rstd").text;
const design_commands_test = @import("../../_test/design_commands.zig");
const designs_mod = @import("../../designs.zig");
const documents = @import("../../documents.zig");
const over = @import("over.zig").over;
const saved_texts = @import("../texts.zig");
const written = @import("../written.zig");
const Fixture = @import("../../_test/frame.zig").Fixture;

const testing = std.testing;
const gpa = testing.allocator;
const Opened = design_commands_test.Opened;

const Texts = struct { documents: [:0]const u8, designs: [:0]const u8 };

fn write(arena: std.mem.Allocator, docs: *const documents.Documents, designs: *const designs_mod.Designs) !Texts {
    return .{
        .documents = try written.write(arena, try saved_texts.takeDocuments(arena, docs)),
        .designs = try written.write(arena, try saved_texts.takeDesigns(arena, designs)),
    };
}

test "ide saved texts: the documents and the form of a frame, in new ones" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const texts: Texts, const path = old: {
        var o: Opened = undefined;
        try o.init("s.form.c");
        defer o.deinit();
        const docs = &o.f.frame.documents;
        try docs.save(testing.io, docs.list.items[0]);
        _ = try o.d.session.add(.label, 40, 20);
        break :old .{ try write(arena, docs, &o.f.frame.designs), try arena.dupe(u8, o.path) };
    };

    var docs: documents.Documents = .init(gpa);
    defer docs.deinit();
    var designs: designs_mod.Designs = .init(gpa, &docs);
    defer designs.deinit();
    const d = try written.read(saved_texts.Documents, arena, texts.documents);
    const f = try written.read(saved_texts.Designs, arena, texts.designs);
    try testing.expectEqual(@as(usize, 0), (try saved_texts.makeDocuments(arena, &d, &docs)).len);
    try testing.expectEqual(@as(usize, 0), (try saved_texts.makeDesigns(arena, &f, &designs)).len);
    try testing.expectEqual(@as(usize, 2), docs.list.items.len);

    const e = designs.find(path) orelse return error.TestUnexpectedResult;
    const design = e.design() orelse return error.TestUnexpectedResult;
    const doc = docs.list.items[0];
    try testing.expect(designs.uses(&doc.buf));
    try testing.expect(doc.syntax != null);
    try testing.expect(doc.stamp != null and doc.saved != null);
    try testing.expectEqual(@as(u64, 1), doc.saves);
    try testing.expectEqual(@as(usize, 1), design.session.controls.items.len);
    try testing.expect(design.dirty() and doc.buf.isModified());
    try testing.expect(try design.session.undo());
    try testing.expectEqual(@as(usize, 0), design.session.controls.items.len);
    try testing.expect(!doc.buf.isModified());

    // written again, the text is the same but for what the undo did
    try testing.expect(try design.session.redo());
    const again = try write(arena, &docs, &designs);
    try testing.expectEqual(texts.designs.len, again.designs.len);
    // a document made later has a number of its own
    const more = try docs.adopt("more.txt", try gpa.dupe(u8, "x"));
    for (docs.list.items[0..2]) |x| try testing.expect(x.id != more.id);
}

test "ide saved texts: a form of one file goes over, and over again" {
    var o: Opened = undefined;
    try o.init("s.form.zig");
    defer o.tmp.cleanup();
    defer o.arena.deinit();
    var more: [2]Fixture = undefined;
    over(&o.f, &more[0], null) catch |err| {
        o.f.deinit();
        return err;
    };
    for (0..2) |_| try more[0].step();
    over(&more[0], &more[1], null) catch |err| {
        more[0].deinit();
        return err;
    };
    defer more[1].deinit();
    for (0..2) |_| try more[1].step();
    const design = more[1].frame.targetDesign() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(o.path, design.sourcePath());
}

test "ide saved texts: one that cannot be made is named, and the others are made" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var docs: documents.Documents = .init(gpa);
    defer docs.deinit();
    var designs: designs_mod.Designs = .init(gpa, &docs);
    defer designs.deinit();
    // `newer` is of a build to come; what is not there is at its default
    const d = try written.read(saved_texts.Documents, arena,
        \\.{ .newer = .{1}, .list = .{
        \\  .{ .path = "a.txt", .text = .{ .original = "ab", .pieces = .{.{ .len = 2, .newer = "x" }} } },
        \\  .{ .path = "b.txt", .text = .{ .pieces = .{.{ .len = 2 }} } },
        \\  .{ .path = "c.txt" },
        \\} }
    );
    const lost = try saved_texts.makeDocuments(arena, &d, &docs);
    try testing.expectEqual(@as(usize, 1), lost.len);
    try testing.expectEqualStrings("b.txt", lost[0]);
    try testing.expectEqual(@as(usize, 2), docs.list.items.len);
    const a = docs.find("a.txt") orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 2), a.buf.len());

    // a form whose files are not open
    const f = try written.read(saved_texts.Designs, arena,
        \\.{ .list = .{.{ .path = "q.form.zig", .design = .{ .file = "q.form.zig" } }} }
    );
    try testing.expectEqual(@as(usize, 1), (try saved_texts.makeDesigns(arena, &f, &designs)).len);
    try testing.expectError(error.Unreadable, written.read(saved_texts.Designs, arena, ".{ .list = 5 }"));
}

fn madeAndFreed(allocator: std.mem.Allocator, saved: *const saved_texts.Documents) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var docs: documents.Documents = .init(allocator);
    defer docs.deinit();
    _ = try saved_texts.makeDocuments(arena.allocator(), saved, &docs);
}

test "ide saved texts: memory running out leaves nothing behind" {
    const p = [_]text.Saved.Piece{.{ .len = 4 }};
    const saved: saved_texts.Documents = .{ .list = &.{
        .{ .path = "a.txt", .text = .{ .original = "a\nb\n", .pieces = &p }, .opened = &p, .saved = &p },
    } };
    try testing.checkAllAllocationFailures(gpa, madeAndFreed, .{&saved});
}
