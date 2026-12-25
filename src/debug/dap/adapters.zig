//! What the known debug adapters are told in their own words (#551): the
//! protocol leaves the arguments of `launch` and `attach` to each adapter,
//! so the names come from a table by the adapter's program, with a target's
//! extra arguments put over them as they are written. From the adapters'
//! own documentation, read 2026-12-23: lldb-dap, `package.json` of its VS
//! Code extension (llvm-project, `lldb/tools/lldb-dap/extension`, 0.6.1);
//! gdb, its manual's "Debug Adapter Protocol"; RIPTIDE's own on Windows's
//! Debugger Engine is rstd's. All take the process to attach to as `pid`.

const std = @import("std");
const Process = @import("../../project/Process.zig");

const Allocator = std.mem.Allocator;
const Value = std.json.Value;

/// The names an adapter reads. `program`, `args`, `cwd` and `pid` are the
/// same in all of them.
pub const Names = struct {
    /// Stops the program where it starts.
    stop_at_entry: []const u8,
    /// `hitCondition` is the hits ignored, not the first hit that stops.
    hits_ignored: bool = false,
    /// `env` is the program's whole environment, not what is put over the
    /// adapter's.
    whole_env: bool = false,
    /// `console: "new"` gives the program a console window of its own.
    new_console: bool = false,
    /// How it is asked to open a crash dump.
    dump: Dump = .core_file,
    /// A variable the adapter itself is started with, unless RIPTIDE's own
    /// environment has it.
    variable: ?Process.Variable = null,
};

pub const Dump = enum {
    /// `attach` with its path as `coreFile`, lldb-dap's way.
    core_file,
    /// `launch` with its path as `dumpPath`, RIPTIDE's own.
    dump_path,
    /// It opens no Windows crash dump.
    none,
};

/// RIPTIDE's own adapter (`riptide dap dbgeng`), by which a project names
/// it.
pub const dbgeng = "dbgeng";

const Known = struct { program: []const u8, names: Names };

/// The adapters known, by what their program's name begins or ends with
/// (`lldb-dap-21`, `x86_64-w64-mingw32-gdb`). Where gdb's `stopOnEntry`
/// stops at the first instruction, its other is where the rest stop.
///
/// lldb-dap 23 debugs through `lldb-server` on Windows, and so loses a stop
/// now and then, the program running on to its end; with this variable it
/// debugs in its own process, as those before it do (#702; to be looked at
/// again with LLVM 24, which has llvm-project's #227353 and #231502).
const known = [_]Known{
    .{ .program = "lldb-dap", .names = .{ .stop_at_entry = default.stop_at_entry, .variable = .{ .name = "LLDB_USE_LLDB_SERVER", .value = "0" } } },
    .{ .program = "gdb", .names = .{ .stop_at_entry = "stopAtBeginningOfMainSubprogram", .hits_ignored = true, .whole_env = true, .dump = .none } },
    .{ .program = dbgeng, .names = .{ .stop_at_entry = default.stop_at_entry, .new_console = true, .dump = .dump_path } },
};

/// The adapter a command line starts: its program, or what `riptide dap`
/// names.
pub fn nameOf(argv: []const []const u8) []const u8 {
    if (argv.len >= 3 and std.mem.eql(u8, argv[1], "dap") and std.mem.eql(u8, argv[2], dbgeng)) return dbgeng;
    return std.Io.Dir.path.stem(argv[0]);
}

/// An adapter not known is taken to read lldb-dap's names.
pub const default: Names = .{ .stop_at_entry = "stopOnEntry" };

/// The names the adapter `program` (a path or a name) reads.
pub fn namesOf(program: []const u8) Names {
    const stem = std.Io.Dir.path.stem(program);
    for (known) |k| {
        if (std.ascii.startsWithIgnoreCase(stem, k.program) or std.ascii.endsWithIgnoreCase(stem, k.program)) return k.names;
    }
    return default;
}

/// The whole environment to start an adapter with, in `arena`, its strings
/// `inherited`'s; null where `inherited` does as it is.
pub fn processEnvironment(arena: Allocator, names: Names, inherited: *const std.process.Environ.Map) Allocator.Error!?[]const Process.Variable {
    const own = names.variable orelse return null;
    if (inherited.get(own.name) != null) return null;
    const out = try arena.alloc(Process.Variable, inherited.count() + 1);
    for (out[0 .. out.len - 1], inherited.keys(), inherited.values()) |*d, k, v| d.* = .{ .name = k, .value = v };
    out[out.len - 1] = own;
    return out;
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
    /// A console window of its own, where the adapter has them.
    new_console: bool = false,
    /// The variables to set, `NAME=value` each.
    env: []const []const u8 = &.{},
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

/// The arguments of `launch` or `attach`, as `how` says, to open the crash
/// dump `path`, in `arena`.
pub fn dumpArguments(arena: Allocator, how: Dump, path: []const u8) (Allocator.Error || error{NoCrashDumps})!Value {
    var o: std.json.ObjectMap = .empty;
    try o.put(arena, switch (how) {
        .core_file => "coreFile",
        .dump_path => "dumpPath",
        .none => return error.NoCrashDumps,
    }, .{ .string = path });
    return .{ .object = o };
}

/// `attach`'s arguments, in `arena`: whether the process then stops is
/// left to the adapter.
pub fn attachArguments(arena: Allocator, x: Attach) Allocator.Error!Value {
    var o: std.json.ObjectMap = .empty;
    try o.put(arena, "pid", .{ .integer = x.process });
    if (std.Io.Dir.path.dirname(x.program) != null) try o.put(arena, "program", .{ .string = x.program });
    return .{ .object = o };
}

/// `launch`'s arguments, in `arena`; `inherited` is the environment under
/// the variables of `l`, for an adapter that takes it whole.
pub fn launchArguments(arena: Allocator, names: Names, l: Launch, inherited: ?*const std.process.Environ.Map) Error!Value {
    var o: std.json.ObjectMap = .empty;
    try o.put(arena, "program", .{ .string = l.program });
    var args: std.json.Array = .init(arena);
    for (l.args) |a| try args.append(.{ .string = a });
    try o.put(arena, "args", .{ .array = args });
    try o.put(arena, "cwd", .{ .string = l.cwd });
    try o.put(arena, names.stop_at_entry, .{ .bool = l.stop_on_entry });
    if (l.new_console and names.new_console) try o.put(arena, "console", .{ .string = "new" });
    if (l.env.len != 0) try o.put(arena, "env", try environment(arena, l.env, inherited));
    try putExtra(arena, &o, l.extra);
    return .{ .object = o };
}

fn environment(arena: Allocator, list: []const []const u8, inherited: ?*const std.process.Environ.Map) Allocator.Error!Value {
    // names compare as the system compares them
    var map: std.process.Environ.Map = .init(arena);
    if (inherited) |m| {
        for (m.keys(), m.values()) |k, v| try map.put(k, v);
    }
    for (list) |s| {
        const i = std.mem.findScalar(u8, s, '=') orelse s.len;
        try map.put(s[0..i], if (i < s.len) s[i + 1 ..] else "");
    }
    var o: std.json.ObjectMap = .empty;
    for (map.keys(), map.values()) |k, v| try o.put(arena, k, .{ .string = v });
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
