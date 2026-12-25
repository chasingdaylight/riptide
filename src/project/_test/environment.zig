//! Tests: a target's variables in the project file and as one text (#699).

const std = @import("std");
const environment = @import("../environment.zig");
const Settings = @import("../Settings.zig");

const testing = std.testing;

test "project: a target's environment, a variable a line in the file and one text to edit" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var s: Settings = try .read(testing.allocator,
        \\target: { executable: "a.exe", environment: "MODE=fast", environment: "none", environment: "DIR=C:\\two words" }
        \\
    );
    defer s.deinit();
    const d = &s.debugging;
    const shown = "MODE=fast \"DIR=C:\\two words\"";
    try testing.expectEqualStrings(shown, try environment.text(a, d.targets.items[0].environment));

    const edited = "MODE=slow  \"SAY=a \"\"b\"\" = c\" EMPTY=";
    try testing.expect(try d.setField(.target, 0, "environment", edited));
    for ([_][]const u8{ "MODE", "=x", "\"A=b" }) |bad| try testing.expect(!try d.setField(.target, 0, "environment", bad));
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    var again: Settings = try .read(testing.allocator, out);
    defer again.deinit();
    const got = again.debugging.targets.items[0].environment;
    const want = [_][]const u8{ "MODE=slow", "SAY=a \"b\" = c", "EMPTY=" };
    try testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try testing.expectEqualStrings(w, g);
    try testing.expect(try d.setField(.target, 0, "environment", ""));
    try testing.expectEqual(0, d.targets.items[0].environment.len);
}
