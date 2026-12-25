//! The branches read from `git for-each-ref`'s output.

const std = @import("std");
const git = @import("../git/__root__.zig");

const testing = std.testing;
const branches = git.branches;

test "git branches: the local ones and the remotes', without a remote's head" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const out = "refs/heads/main \nrefs/heads/topic/one \nrefs/remotes/origin/HEAD refs/remotes/origin/main\nrefs/remotes/origin/main \nrefs/remotes/origin/topic/two \n";
    const list = try branches.parse(arena.allocator(), out);
    try testing.expectEqual(@as(usize, 4), list.len);
    try testing.expectEqualStrings("topic/one", list[1].name);
    try testing.expectEqualStrings("", list[1].remote);
    try testing.expectEqualStrings("topic/one", list[1].shown());
    try testing.expectEqualStrings("topic/two", list[3].name);
    try testing.expectEqualStrings("origin", list[3].remote);
    try testing.expectEqualStrings("origin/topic/two", list[3].shown());
    try testing.expectEqualStrings("refs/remotes/origin/topic/two", list[3].ref);
    try testing.expect(branches.hasLocal(list, "main"));
    try testing.expect(!branches.hasLocal(list, "topic/two"));
    try testing.expect(branches.Branch.of("refs/tags/v1") == null);
}
