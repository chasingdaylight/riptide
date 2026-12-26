//! Build configurations (#288): named sets of `zig build`'s options in the
//! project's settings file (`configuration: {name: Release, optimize:
//! ReleaseFast}`), as the RAD Debugger's project file keeps its `target`s,
//! one of them current; `build` and `run_program` pass the current one's.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const CompileCommands = @import("CompileCommands.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

pub const Configuration = struct {
    name: []const u8 = "",
    /// `-Doptimize`: `Debug`, `ReleaseSafe`, `ReleaseFast` or `ReleaseSmall`;
    /// empty for the build's default.
    optimize: []const u8 = "",
    /// `-Dtarget`, as `x86_64-windows-gnu`; empty for the machine's.
    target: []const u8 = "",
    /// The step `build` runs with it; empty for the project's `build_step`.
    build_step: []const u8 = "",
    /// More arguments of `zig build`, as a command line: `-Dlog=true`.
    options: []const u8 = "",
    /// The program's arguments, after `--` for the run step.
    arguments: []const u8 = "",
};

/// The node of the settings file each is, and its fields, by name.
pub const node_name = "configuration";
const fields = [_][]const u8{ "name", "optimize", "target", "build_step", "options", "arguments" };

/// Every top-level configuration of `root`, in order, its strings in
/// `gpa`; one with no name is passed over.
pub fn read(gpa: Allocator, arena: Allocator, root: *const Node) Allocator.Error![]Configuration {
    var out: std.ArrayList(Configuration) = .empty;
    errdefer out.deinit(gpa);
    errdefer free(gpa, out.items);
    var it = root.first;
    while (it) |n| : (it = n.next) {
        if (!std.mem.eql(u8, n.string, node_name)) continue;
        var c: Configuration = .{};
        inline for (fields) |f| if (n.childFromString(f)) |v| if (v.first) |s| {
            @field(c, f) = try metadesk.escape.raw(arena, s.string);
        };
        if (c.name.len == 0) continue;
        try out.append(gpa, try dupe(gpa, c));
    }
    return out.toOwnedSlice(gpa);
}

/// `c` with its strings in `gpa`.
pub fn dupe(gpa: Allocator, c: Configuration) Allocator.Error!Configuration {
    var out: Configuration = .{};
    errdefer freeOne(gpa, out);
    inline for (fields) |f| @field(out, f) = try gpa.dupe(u8, @field(c, f));
    return out;
}

fn freeOne(gpa: Allocator, c: Configuration) void {
    inline for (fields) |f| gpa.free(@field(c, f));
}

/// Frees what `read` or `dupe` made.
pub fn free(gpa: Allocator, list: []const Configuration) void {
    for (list) |c| freeOne(gpa, c);
}

/// `c` as config text, which `read` reads back.
pub fn text(arena: Allocator, c: Configuration) Allocator.Error![]const u8 {
    const n = try Node.new(arena, null, node_name);
    inline for (fields) |f| _ = try Node.new(arena, try Node.new(arena, n, f), @field(c, f));
    return metadesk.text(arena, n);
}

/// What `c` adds to `zig build STEP`, in `arena`: `-Doptimize`, `-Dtarget`
/// and its options; then, for the run step, `--` and the program's
/// arguments. Quotes group words (`CompileCommands.split`).
pub fn args(arena: Allocator, c: Configuration, run: bool) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    if (c.optimize.len != 0) try out.append(arena, try arena.print("-Doptimize={s}", .{c.optimize}));
    if (c.target.len != 0) try out.append(arena, try arena.print("-Dtarget={s}", .{c.target}));
    try out.appendSlice(arena, try CompileCommands.split(arena, c.options));
    if (run and c.arguments.len != 0) {
        try out.append(arena, "--");
        try out.appendSlice(arena, try CompileCommands.split(arena, c.arguments));
    }
    return out.items;
}
