//! riptide resources: writes a project's resources.rc from its forms' icons

const std = @import("std");

const resource_script = @import("../code/resource_script.zig");
const resources = @import("../code/resources.zig");

/// Writes the resource script of the folder `args` names, or of the working
/// folder. Returns the program's exit code.
pub fn run(arena: std.mem.Allocator, io: std.Io, args: []const []const u8, out: *std.Io.Writer) !u8 {
    if (args.len > 1) {
        try out.writeAll("riptide resources: name one folder, or none for this one\n");
        return 2;
    }
    const root = if (args.len == 1) args[0] else ".";
    const outcome = try resource_script.update(arena, io, root);
    const at = try std.Io.Dir.path.join(arena, &.{ root, resources.file_name });
    switch (outcome) {
        .written => |n| try out.print("{s}: written, {d} {s}\n", .{ at, n, plural(n) }),
        .unchanged => |n| try out.print("{s}: unchanged, {d} {s}\n", .{ at, n, plural(n) }),
        .none => try out.print("{s}: no form names an icon; nothing written\n", .{at}),
        .clash, .unreadable, .failed => {
            try out.print("riptide resources: {s}\n", .{(try outcome.say(arena)) orelse "failed"});
            return 1;
        },
    }
    return 0;
}

fn plural(n: usize) []const u8 {
    return if (n == 1) "resource" else "resources";
}
