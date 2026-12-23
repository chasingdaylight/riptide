//! riptide package: `check`, whether manifests read as RIPTIDE reads them,
//! for the index repository's CI and for a manifest written by hand; the
//! index and the store's commands are `package_store.zig`'s.

const std = @import("std");
const packages = @import("../packages/__root__.zig");
const store = @import("package_store.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Index = packages.Index;
const Manifest = packages.Manifest;

pub const usage = "riptide package check FOLDER | FILE.riptide_package...\n       " ++ store.usage;
pub const Context = store.Context;

/// Runs `riptide package ARGS`; returns the program's exit code.
pub fn run(arena: Allocator, io: Io, ctx: Context, args: []const []const u8, out: *Io.Writer) !u8 {
    if (try store.run(arena, io, ctx, args, out)) |code| return code;
    if (args.len < 2 or !std.mem.eql(u8, args[0], "check")) {
        try out.print("riptide package: {s}\n", .{usage});
        return 2;
    }
    var bad: usize = 0;
    var good: usize = 0;
    for (args[1..]) |path| {
        if (std.mem.endsWith(u8, path, Manifest.file_ending)) {
            const text = Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(Index.max_manifest_bytes)) catch |err| {
                try out.print("{s}: cannot be read: {t}\n", .{ path, err });
                bad += 1;
                continue;
            };
            if (try report(out, path, try Index.readText(arena, path, text))) good += 1 else bad += 1;
            continue;
        }
        var dir = Io.Dir.cwd().openDir(io, path, .{ .iterate = true }) catch |err| {
            try out.print("{s}: not a folder of manifests nor a manifest: {t}\n", .{ path, err });
            bad += 1;
            continue;
        };
        defer dir.close(io);
        const index = Index.readDir(arena, io, dir) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                try out.print("{s}: cannot be read: {t}\n", .{ path, err });
                bad += 1;
                continue;
            },
        };
        for (index.entries) |e| {
            const where = try std.mem.join(arena, "/", &.{ std.mem.trimEnd(u8, path, "/\\"), e.path });
            if (try report(out, where, e.result)) good += 1 else bad += 1;
        }
    }
    try out.print("{d} manifests read, {d} not\n", .{ good, bad });
    return if (bad == 0) 0 else 1;
}

/// Says what `result` is; true when it was read.
fn report(out: *Io.Writer, path: []const u8, result: Manifest.Result) Io.Writer.Error!bool {
    switch (result) {
        .ok => |m| {
            try out.print("{s}: {s} {s}, {s}\n", .{ path, m.name, m.version_text, m.kindName() });
            return true;
        },
        .bad => |p| {
            if (p.line == 0) try out.print("{s}: {s}\n", .{ path, p.message }) else try out.print("{s}:{d}: {s}\n", .{ path, p.line, p.message });
            return false;
        },
    }
}
