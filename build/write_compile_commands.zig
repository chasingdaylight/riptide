//! The program of the step "compile-commands" (`compile_commands.zig`).
//! Arguments: the repository's folder, a file with a folder of libc headers
//! on each line, then `--flags FLAG... --files FILE...` as often as needed.

const std = @import("std");

const file_name = @import("CompileCommands").file_name;

const Io = std.Io;

const Entry = struct {
    directory: []const u8,
    file: []const u8,
    arguments: []const []const u8,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return error.MissingArguments;

    // Zig's libc headers in place of the system's, after Clang's own as in
    // Zig's order (`ZIG_VERBOSE_CC=1 zig cc`); cspell:ignore nostdlibinc
    var common: std.ArrayList([]const u8) = .empty;
    try common.append(arena, "-nostdlibinc");
    const libc = try Io.Dir.cwd().readFileAlloc(io, args[2], arena, .limited(1 << 16));
    var lines = std.mem.tokenizeAny(u8, libc, "\r\n");
    while (lines.next()) |dir| try common.appendSlice(arena, &.{ "-idirafter", dir });

    var root = try Io.Dir.cwd().openDir(io, args[1], .{});
    defer root.close(io);
    const directory = try Io.Dir.path.resolveAlloc(arena, &.{args[1]});

    var entries: std.array_hash_map.String(Entry) = .empty;
    var flags: std.ArrayList([]const u8) = .empty;
    var in_files = false;
    for (args[3..]) |arg| {
        if (std.mem.eql(u8, arg, "--flags")) {
            flags = .empty;
            in_files = false;
        } else if (std.mem.eql(u8, arg, "--files")) {
            in_files = true;
        } else if (in_files) {
            const file = try Io.Dir.path.resolveAlloc(arena, &.{arg});
            const entry = try entries.getOrPut(arena, file);
            if (entry.found_existing) continue;
            const arguments = try std.mem.concat(arena, []const u8, &.{ &.{"clang"}, flags.items, common.items, &.{ "-c", file } });
            entry.value_ptr.* = .{ .directory = directory, .file = file, .arguments = arguments };
        } else {
            try flags.append(arena, arg);
        }
    }

    const text = try arena.print("{f}\n", .{std.json.fmt(entries.values(), .{ .whitespace = .indent_2 })});
    // clangd reads the file again when it changes
    const old: []const u8 = root.readFileAlloc(io, file_name, arena, .limited(1 << 26)) catch |err| switch (err) {
        error.FileNotFound => "",
        else => return err,
    };
    if (!std.mem.eql(u8, old, text)) try root.writeFile(io, .{ .sub_path = file_name, .data = text });
}
