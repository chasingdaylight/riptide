//! Tests: a form changed and not saved, and a new one whose files are not
//! there yet, are there again in the designer (#772).

const std = @import("std");
const form_files = @import("../../../code/files.zig");
const Design = @import("../../../designer/Design.zig");
const Rig = @import("Rig.zig");
const Session = @import("../Session.zig");

const testing = std.testing;
const Fixture = Rig.Fixture;

fn designOf(r: *Rig, f: *Fixture, sub: []const u8) !*Design {
    const e = f.frame.designs.find(try r.path(sub)) orelse return error.TestUnexpectedResult;
    return e.design() orelse error.TestUnexpectedResult;
}

test "ide session: forms not saved, one of them new" {
    var r: Rig = undefined;
    try r.init(testing.io);
    defer r.deinit();
    const where = try form_files.paths(r.arena.allocator(), "s.form.zig");
    const fresh = try form_files.new(r.arena.allocator(), &where);
    try r.put("p/s.form.zig", fresh.texts[0]);
    for ([_][]const u8{ "p/s.form.zig", "p/new.form.c" }) |name| {
        {
            var f: Fixture = undefined;
            try r.open(&f, "p");
            try f.frame.queue.push("new_form", .{ .string = try r.path(name) });
            try r.show(&f, name);
            _ = try (try designOf(&r, &f, name)).session.add(.label, 40, 20);
            for (0..2) |_| try f.step();
            try testing.expect(try r.close(&f));
        }
        var f: Fixture = undefined;
        try r.open(&f, "p");
        defer f.deinit();
        const d = try designOf(&r, &f, name);
        try testing.expectEqual(@as(usize, 1), d.session.controls.items.len);
        try testing.expect(d.dirty());
        try testing.expectEqual(@as(usize, 0), try r.count(".unread"));
        // for the next one alone
        try f.frame.queue.push("save", .{ .tab = f.frame.last_design_tab });
        try f.frame.queue.push("close_tab", .{ .tab = f.frame.last_design_tab });
        for (0..3) |_| try f.step();
        try testing.expect(try Session.keep(&f.frame));
    }
}
