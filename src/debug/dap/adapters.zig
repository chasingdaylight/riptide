//! What the known debug adapters are told in their own words (#551): the
//! protocol leaves the arguments of `launch` and `attach` to each adapter,
//! so the names come from a table by the adapter's program, with a target's
//! extra arguments put over them as they are written. From the adapters'
//! own documentation, read 2026-12-23: lldb-dap, `package.json` of its VS
//! Code extension (llvm-project, `lldb/tools/lldb-dap/extension`, 0.6.1);
//! gdb, its manual's "Debug Adapter Protocol"; cpptools (`OpenDebugAD7` for
//! `cppdbg`, `vsdbg` for `cppvsdbg`), `Extension/package.json` of
//! vscode-cpptools (1.36.0) and `OpenDebugAD7` of MIEngine, which finds its
//! engine by `initialize`'s `adapterID`.

// cspell:ignore cppdbg cppvsdbg vsdbg

const std = @import("std");

const Allocator = std.mem.Allocator;
const Value = std.json.Value;

/// The names an adapter reads. `program`, `args` and `cwd` are the same in
/// all of them.
pub const Names = struct {
    /// `initialize`'s `adapterID`; empty for the program's name.
    id: []const u8 = "",
    /// Stops the program where it starts.
    stop_at_entry: []const u8,
    /// `attach`'s process ID.
    process: []const u8,
};

const Known = struct { program: []const u8, names: Names };

/// The adapters known, by what their program's name begins or ends with
/// (`lldb-dap-21`, `x86_64-w64-mingw32-gdb`). Where gdb's `stopOnEntry`
/// stops at the first instruction, its other is where the rest stop.
const known = [_]Known{
    .{ .program = "lldb-dap", .names = default },
    .{ .program = "gdb", .names = .{ .stop_at_entry = "stopAtBeginningOfMainSubprogram", .process = "pid" } },
    .{ .program = "OpenDebugAD7", .names = .{ .id = "cppdbg", .stop_at_entry = "stopAtEntry", .process = "processId" } },
    .{ .program = "vsdbg", .names = .{ .id = "cppvsdbg", .stop_at_entry = "stopAtEntry", .process = "processId" } },
};

/// An adapter not known is taken to read lldb-dap's names.
pub const default: Names = .{ .stop_at_entry = "stopOnEntry", .process = "pid" };

/// The names the adapter `program` (a path or a name) reads.
pub fn namesOf(program: []const u8) Names {
    const stem = std.Io.Dir.path.stem(program);
    for (known) |k| {
        if (std.ascii.startsWithIgnoreCase(stem, k.program) or std.ascii.endsWithIgnoreCase(stem, k.program)) return k.names;
    }
    return default;
}

pub const Error = Allocator.Error || error{
    /// The extra arguments are not a JSON object.
    BadExtraArguments,
};

/// What a launch gives in every adapter's words.
pub const Launch = struct {
    program: []const u8,
    args: []const []const u8 = &.{},
    cwd: []const u8,
    stop_on_entry: bool = false,
    /// A JSON object whose members are given as they are, in place of those
    /// of the same name; empty for none.
    extra: []const u8 = "",
};

/// What an attach gives in every adapter's words.
pub const Attach = struct {
    process: u32,
    /// The program's name, or its path where known; only a path is given.
    program: []const u8 = "",
};

/// `attach`'s arguments, in `arena`: whether the process then stops is
/// left to the adapter.
pub fn attachArguments(arena: Allocator, names: Names, x: Attach) Allocator.Error!Value {
    var o: std.json.ObjectMap = .empty;
    try o.put(arena, names.process, .{ .integer = x.process });
    if (std.Io.Dir.path.dirname(x.program) != null) try o.put(arena, "program", .{ .string = x.program });
    return .{ .object = o };
}

/// `launch`'s arguments, in `arena`.
pub fn launchArguments(arena: Allocator, names: Names, l: Launch) Error!Value {
    var o: std.json.ObjectMap = .empty;
    try o.put(arena, "program", .{ .string = l.program });
    var args: std.json.Array = .init(arena);
    for (l.args) |a| try args.append(.{ .string = a });
    try o.put(arena, "args", .{ .array = args });
    try o.put(arena, "cwd", .{ .string = l.cwd });
    try o.put(arena, names.stop_at_entry, .{ .bool = l.stop_on_entry });
    try putExtra(arena, &o, l.extra);
    return .{ .object = o };
}

fn putExtra(arena: Allocator, o: *std.json.ObjectMap, extra: []const u8) Error!void {
    if (std.mem.trim(u8, extra, " \t\r\n").len == 0) return;
    const v = std.json.parseFromSliceLeaky(Value, arena, extra, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.BadExtraArguments,
    };
    if (v != .object) return error.BadExtraArguments;
    var it = v.object.iterator();
    while (it.next()) |kv| try o.put(arena, kv.key_ptr.*, kv.value_ptr.*);
}

test {
    _ = @import("_test/adapters.zig");
}
