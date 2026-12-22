//! How a run step of the build starts its test binary (#341), read from the
//! build's configuration as Zig 0.17.1's `Maker/Step/Run.zig` reads it: the
//! arguments after the binary's own, the folder it runs in and the
//! environment, which is the whole of it when the step sets one. Paths
//! are resolved against the project's folder; one only the build knows (a
//! generated file, a dependency's output) cannot be, and the launch says so.

const std = @import("std");
const Process = @import("Process.zig");

const Allocator = std.mem.Allocator;
const Configuration = std.Build.Configuration;
const Dir = std.Io.Dir;

pub const Launch = struct {
    /// What comes after the binary's path, before `--listen=-`.
    args: []const []const u8 = &.{},
    /// The folder it runs in; empty for the project's.
    cwd: []const u8 = "",
    /// Its whole environment; null for RIPTIDE's, as the build passes its own.
    env: ?[]const Process.Variable = null,
    /// Why it cannot be started as the build starts it; null when it can.
    unresolved: ?[]const u8 = null,
};

/// How run step `run` starts its binary, its paths under `root`, in `arena`.
pub fn of(arena: Allocator, c: *const Configuration, run: Configuration.Step.Run, root: []const u8) Allocator.Error!Launch {
    var out: Launch = .{};
    var args: std.ArrayList([]const u8) = .empty;
    for (run.args.slice, 0..) |index, i| {
        const arg = index.get(c);
        const prefix = if (arg.prefix.value) |p| p.slice(c) else "";
        const suffix = if (arg.suffix.value) |p| p.slice(c) else "";
        switch (arg.flags.tag) {
            // the binary itself comes first
            .artifact => if (i == 0 and arg.producer.value == run.producer.value) continue else {
                out.unresolved = "an argument is another artifact of the build";
            },
            .string => try args.append(arena, prefix),
            .path_file, .path_directory => {
                // zwanzig-disable-next-line optional-unwrap -- a path argument has its path
                const path = try resolve(arena, c, arg.path.value.?.get(c), root) orelse {
                    out.unresolved = "an argument is a path only the build knows";
                    continue;
                };
                try args.append(arena, try std.mem.concat(arena, u8, &.{ prefix, path, suffix }));
            },
            // the arguments after `--`, which a run of the tests is not given
            .passthru => {},
            // the emulators are off unless asked for
            .enable_darling, .enable_qemu, .enable_rosetta, .enable_wasmtime, .enable_wine => if (arg.suffix.value != null) try args.append(arena, suffix),
            .file_content, .output_file, .output_directory => out.unresolved = "an argument is a file the build reads or writes",
        }
    }
    out.args = args.items;
    if (run.cwd.value) |lp| {
        if (try resolve(arena, c, lp.get(c), root)) |cwd| out.cwd = cwd else out.unresolved = "its working folder is one only the build knows";
    }
    if (run.environ_map.value) |index| {
        const map = index.get(c);
        const keys = map.keys.slice(c);
        const vars = try arena.alloc(Process.Variable, keys.len);
        for (keys, map.values.slice(c), vars) |k, v, *d| d.* = .{ .name = k.slice(c), .value = v.slice(c) };
        out.env = vars;
    }
    return out;
}

/// The path `lp` names, under `root`; null for one only the build knows.
fn resolve(arena: Allocator, c: *const Configuration, lp: Configuration.LazyPath, root: []const u8) Allocator.Error!?[]const u8 {
    return switch (lp) {
        .source_path => |sp| if (sp.owner.get(c)) |package|
            try Dir.path.resolveAlloc(arena, &.{ root, package.root_path.slice(c), sp.sub_path.slice(c) })
        else
            try Dir.path.resolveAlloc(arena, &.{ root, sp.sub_path.slice(c) }),
        .relative => |r| switch (r.flags.base) {
            .cwd, .build_root => try Dir.path.resolveAlloc(arena, &.{ root, r.sub_path.slice(c) }),
            // `Build.start` gives the build `--cache-dir .zig-cache`
            .local_cache => try Dir.path.resolveAlloc(arena, &.{ root, ".zig-cache", r.sub_path.slice(c) }),
            else => null,
        },
        .generated => null,
    };
}

/// The time limit of each test that `--test-timeout` gives in `argv`, as
/// the build reads it (`500ms`, `10s`, `2m`); null for none.
pub fn timeout(argv: []const []const u8) ?u64 {
    const units = [_]struct { []const u8, u64 }{
        .{ "ns", 1 },
        .{ "nanosecond", 1 },
        .{ "us", std.time.ns_per_us },
        .{ "microsecond", std.time.ns_per_us },
        .{ "ms", std.time.ns_per_ms },
        .{ "millisecond", std.time.ns_per_ms },
        .{ "s", std.time.ns_per_s },
        .{ "second", std.time.ns_per_s },
        .{ "m", std.time.ns_per_min },
        .{ "minute", std.time.ns_per_min },
        .{ "h", std.time.ns_per_hour },
        .{ "hour", std.time.ns_per_hour },
    };
    var found: ?[]const u8 = null;
    for (argv, 0..) |a, i| {
        if (std.mem.eql(u8, a, "--")) break;
        if (std.mem.eql(u8, a, "--test-timeout") and i + 1 < argv.len) found = argv[i + 1];
    }
    const text = found orelse return null;
    const end = std.mem.findLastNone(u8, text, "abcdefghijklmnopqrstuvwxyz") orelse return null;
    const n = std.fmt.parseFloat(f64, text[0 .. end + 1]) catch return null;
    const unit = text[end + 1 ..];
    for (units) |u| if (std.mem.eql(u8, unit, u[0])) return std.math.lossyCast(u64, n * @as(f64, @floatFromInt(u[1])));
    return null;
}
