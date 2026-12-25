//! Tests: what `zig build test --summary all` says of the tests, read from
//! its output as Zig 0.17 writes it.

const std = @import("std");
const tests = @import("../tests.zig");
const test_results = @import("../test_results.zig");

const testing = std.testing;

const failed =
    \\test
    \\+- run test app 1 pass, 1 skip, 1 fail (3 total)
    \\error: 'main.test.adds' failed:
    \\       expected 4, found 5
    \\       C:\zig\lib\std\testing.zig:93:17: 0x7ff6 in expectEqualInner (test_zcu.obj)
    \\                       return error.TestExpectedEqual;
    \\       C:\p\app\src\main.zig:9:5: 0x7ff7 in test.adds (test_zcu.obj)
    \\           try std.testing.expectEqual(4, add(2, 3));
    \\           ^
    \\error: 'main.test.keeps' leaked 1 allocations:
    \\       C:\p\app\src\main.zig:14:30: 0x7ff8 in test.keeps (test_zcu.obj)
    \\failed command: C:\p\app\.zig-cache\o\1\test.exe --listen=-
    \\
    \\Build Summary: 3/5 steps succeeded (1 failed); 1/3 tests passed (1 skipped, 1 failed)
    \\test transitive failure
    \\+- run test app 1 pass, 1 skip, 1 fail (3 total); 1 leaks
    \\   +- compile test app Debug native success 2s MaxRSS:150M
    \\+- run test lib 12 pass (12 total) 40ms MaxRSS:3M
    \\
;

test "project tests: a run's counts, failures and their places" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const r = try tests.parse(arena.allocator(), failed, "C:\\p\\app");
    try testing.expectEqualStrings("3/5 steps succeeded (1 failed); 1/3 tests passed (1 skipped, 1 failed)", r.summary);
    // the tree's line of a step stands for the one before it
    try testing.expectEqual(@as(usize, 2), r.steps.len);
    const app = r.steps[0];
    try testing.expectEqualStrings("app", app.name);
    try testing.expectEqual(@as(u32, 1), app.pass);
    try testing.expectEqual(@as(u32, 1), app.skip);
    try testing.expectEqual(@as(u32, 1), app.fail);
    try testing.expectEqual(@as(u32, 1), app.leaks);
    try testing.expectEqual(@as(u32, 3), app.total);
    try testing.expect(app.failed());
    const lib = r.steps[1];
    try testing.expectEqual(@as(u32, 12), lib.pass);
    try testing.expectEqualStrings("40ms", lib.time);
    try testing.expect(!lib.failed());

    try testing.expectEqual(@as(usize, 2), r.failures.len);
    const adds = r.failures[0];
    try testing.expectEqualStrings("adds", adds.shortName());
    try testing.expectEqual(tests.Failure.Kind.failed, adds.kind);
    try testing.expect(std.mem.startsWith(u8, adds.text, "expected 4, found 5\n"));
    // the project's place, not the standard library's
    const place = adds.place orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("C:\\p\\app\\src\\main.zig", place.path);
    try testing.expectEqual(@as(u32, 9), place.line);
    const keeps = r.failures[1];
    try testing.expectEqual(tests.Failure.Kind.leaked, keeps.kind);
    try testing.expectEqualStrings("1 allocations", keeps.text[0.."1 allocations".len]);
    try testing.expectEqual(@as(u32, 14), (keeps.place orelse return error.TestUnexpectedResult).line);

    // a run that wrote no summary
    const none = try tests.parse(arena.allocator(), "error: no step named 'test'\n", "");
    try testing.expectEqual(@as(usize, 0), none.steps.len + none.failures.len);
}

test "project tests: the summary's results where the protocol is not spoken" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try test_results.fromSummary(a, try tests.parse(a, failed, "C:\\p\\app"));
    // the binaries' counts, and the failures apart from them
    try testing.expectEqual(@as(usize, 2), r.binaries.len);
    try testing.expect(!r.binaries[0].listed);
    try testing.expectEqual(@as(usize, 2), r.tests.len);
    const c = r.counts();
    try testing.expectEqual(@as(u32, 13), c.pass);
    try testing.expectEqual(@as(u32, 1), c.fail);
    try testing.expectEqual(@as(u32, 1), c.leaked);
    try testing.expectEqual(@as(u32, 15), c.total);
    try testing.expectEqual(@as(u32, 1), r.countsOf(0).fail);
    try testing.expectEqualStrings("13 passed, 1 failed, 1 leaked, 1 skipped", try test_results.line(a, c));
}
