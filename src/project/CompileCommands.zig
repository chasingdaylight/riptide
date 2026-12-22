//! A project's `compile_commands.json`, the compilation database Clang's
//! tools read: for each C file, the folder its command runs in and the
//! command's arguments; and from those, the file's include paths, macros
//! and other flags.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const path = Io.Dir.path;

const CompileCommands = @This();

pub const file_name = "compile_commands.json";

pub const Entry = struct {
    /// The file, resolved against the folder.
    file: []const u8,
    directory: []const u8,
    /// The command's arguments, the compiler first.
    args: []const []const u8,
};

/// What a file's command says of how it is compiled.
pub const Flags = struct {
    /// Folders searched for headers (`-I`, `-isystem`, `-iquote`), made
    /// absolute against the command's folder.
    include_paths: []const []const u8 = &.{},
    /// Macros defined (`-D`), as `NAME` or `NAME=VALUE`.
    defines: []const []const u8 = &.{},
    /// The language standard (`-std=`) and the target (`-target`).
    standard: []const u8 = "",
    target: []const u8 = "",
};

pub const ReadError = Allocator.Error || error{NotADatabase};

arena: std.heap.ArenaAllocator,
entries: []const Entry = &.{},

pub fn deinit(self: *CompileCommands) void {
    self.arena.deinit();
}

/// The database of `root`'s `compile_commands.json`; null when there is
/// none or it cannot be read.
pub fn load(gpa: Allocator, io: Io, root: []const u8) ReadError!?CompileCommands {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const p = try path.join(scratch.allocator(), &.{ if (root.len == 0) "." else root, file_name });
    const text = Io.Dir.cwd().readFileAlloc(io, p, scratch.allocator(), .limited(1 << 28)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    return try parse(gpa, text);
}

/// The database of `text`, a JSON array of objects with `directory`,
/// `file`, and `arguments` or `command`.
pub fn parse(gpa: Allocator, text: []const u8) ReadError!CompileCommands {
    var self: CompileCommands = .{ .arena = .init(gpa) };
    errdefer self.deinit();
    const a = self.arena.allocator();
    const value = std.json.parseFromSliceLeaky(std.json.Value, a, text, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.NotADatabase,
    };
    const array = switch (value) {
        .array => |arr| arr.items,
        else => return error.NotADatabase,
    };
    var out: std.ArrayList(Entry) = .empty;
    for (array) |item| {
        const obj = switch (item) {
            .object => |o| o,
            else => continue,
        };
        const directory = stringOf(obj.get("directory")) orelse "";
        const file = stringOf(obj.get("file")) orelse continue;
        const args: []const []const u8 = if (obj.get("arguments")) |v| switch (v) {
            .array => |arr| strings: {
                const list = try a.alloc([]const u8, arr.items.len);
                var n: usize = 0;
                for (arr.items) |s| if (stringOf(s)) |str| {
                    list[n] = str;
                    n += 1;
                };
                break :strings list[0..n];
            },
            else => continue,
        } else if (stringOf(obj.get("command"))) |cmd| try split(a, cmd) else continue;
        const full = try path.resolveAlloc(a, &.{ directory, file });
        try out.append(a, .{ .file = full, .directory = directory, .args = args });
    }
    self.entries = out.items;
    return self;
}

fn stringOf(v: ?std.json.Value) ?[]const u8 {
    return switch (v orelse return null) {
        .string => |s| s,
        else => null,
    };
}

/// The words of a command line: split at spaces, with double quotes
/// around words with spaces and `\"` for a quote; other backslashes are
/// kept, as in Windows paths.
pub fn split(arena: Allocator, cmd: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var word: std.ArrayList(u8) = .empty;
    var in_word = false;
    var quoted = false;
    var i: usize = 0;
    while (i < cmd.len) : (i += 1) {
        const c = cmd[i];
        if (c == '\\' and i + 1 < cmd.len and cmd[i + 1] == '"') {
            try word.append(arena, '"');
            in_word = true;
            i += 1;
        } else if (c == '"') {
            quoted = !quoted;
            in_word = true;
        } else if ((c == ' ' or c == '\t') and !quoted) {
            if (in_word) try out.append(arena, try word.toOwnedSlice(arena));
            in_word = false;
        } else {
            try word.append(arena, c);
            in_word = true;
        }
    }
    if (in_word) try out.append(arena, try word.toOwnedSlice(arena));
    return out.items;
}

/// `args` as one command line, which `split` reads back: a word with a
/// space, a tab or a quote in double quotes, `\"` for a quote.
pub fn join(arena: Allocator, args: []const []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (args, 0..) |a, i| {
        if (i != 0) try out.append(arena, ' ');
        const quote = a.len == 0 or std.mem.findAny(u8, a, " \t\"") != null;
        if (quote) try out.append(arena, '"');
        for (a) |c| {
            if (c == '"') try out.append(arena, '\\');
            try out.append(arena, c);
        }
        if (quote) try out.append(arena, '"');
    }
    return out.items;
}

/// The entry of the file `file`, compared as paths resolved: separators
/// either way, letters of either case.
pub fn find(self: *const CompileCommands, arena: Allocator, file: []const u8) Allocator.Error!?*const Entry {
    const resolved = try path.resolveAlloc(arena, &.{file});
    for (self.entries) |*e| if (samePath(e.file, resolved)) return e;
    return null;
}

/// Whether `a` and `b` name the same path, as Windows compares them.
pub fn samePath(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        const xs = if (x == '\\') '/' else std.ascii.toLower(x);
        const ys = if (y == '\\') '/' else std.ascii.toLower(y);
        if (xs != ys) return false;
    }
    return true;
}

/// What `e`'s arguments say, in `arena`.
pub fn flags(arena: Allocator, e: *const Entry) Allocator.Error!Flags {
    var includes: std.ArrayList([]const u8) = .empty;
    var defines: std.ArrayList([]const u8) = .empty;
    var out: Flags = .{};
    var i: usize = 1;
    while (i < e.args.len) : (i += 1) {
        const arg = e.args[i];
        const next: ?[]const u8 = if (i + 1 < e.args.len) e.args[i + 1] else null;
        if (valueOf(arg, next, &.{ "-I", "-isystem", "-iquote", "-idirafter" })) |v| {
            if (v.separate) i += 1;
            try includes.append(arena, try path.resolveAlloc(arena, &.{ e.directory, v.text }));
        } else if (valueOf(arg, next, &.{"-D"})) |v| {
            if (v.separate) i += 1;
            try defines.append(arena, v.text);
        } else if (std.mem.startsWith(u8, arg, "-std=")) {
            out.standard = arg["-std=".len..];
        } else if (std.mem.startsWith(u8, arg, "--target=")) {
            out.target = arg["--target=".len..];
        } else if (std.mem.eql(u8, arg, "-target")) {
            if (next) |n| out.target = n;
            i += 1;
        }
    }
    out.include_paths = includes.items;
    out.defines = defines.items;
    return out;
}

const Value = struct { text: []const u8, separate: bool };

/// The value of the option `arg` if it is one of `names`, joined to it
/// (`-Ifoo`) or the argument after it (`-I foo`).
fn valueOf(arg: []const u8, next: ?[]const u8, names: []const []const u8) ?Value {
    for (names) |n| {
        if (!std.mem.startsWith(u8, arg, n)) continue;
        if (arg.len > n.len) return .{ .text = arg[n.len..], .separate = false };
        return .{ .text = next orelse return null, .separate = true };
    }
    return null;
}
