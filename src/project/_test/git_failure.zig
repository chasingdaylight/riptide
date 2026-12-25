//! The line of git's output that says why it failed.

const std = @import("std");
const git = @import("../git/__root__.zig");

const testing = std.testing;
const line = git.failure.line;

test "git failure: a push's rejection, not the address before it" {
    const errors = "To ssh://git@example.invalid:2200/a/b.git\n ! [rejected]        main -> main (fetch first)\nerror: failed to push some refs\nhint: Updates were rejected\n";
    try testing.expectEqualStrings("! [rejected]        main -> main (fetch first)", line(errors, ""));
}

test "git failure: a merge's conflicts, said on standard output" {
    const output = "Auto-merging a.c\nCONFLICT (content): Merge conflict in a.c\n";
    try testing.expectEqualStrings("CONFLICT (content): Merge conflict in a.c", line("The stash entry is kept\n", output));
    try testing.expectEqualStrings("Automatic merge failed; fix conflicts and then commit the result.", line("From ssh://example.invalid/a\n", output ++ "Automatic merge failed; fix conflicts and then commit the result.\n"));
}

test "git failure: advice and a prompt without a terminal passed over" {
    try testing.expectEqualStrings("fatal: Need to specify how to reconcile divergent branches.", line("hint: You have divergent branches\r\nhint:\r\nfatal: Need to specify how to reconcile divergent branches.\r\n", ""));
    try testing.expectEqualStrings("fatal: could not read Username", line("bash: line 1: /dev/tty: No such device or address\nerror: failed to execute prompt script (exit code 1)\nfatal: could not read Username\n", ""));
    try testing.expectEqualStrings("Host key verification failed.", line("Host key verification failed.\nfatal: Could not read from remote repository.\n", ""));
    try testing.expectEqualStrings("", line("remote:\n", "\n"));
}
