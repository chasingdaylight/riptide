//! What the project keeps for the debugger: its targets, its breakpoints
//! and its watch expressions, as the RAD Debugger's project file keeps them
//! (the `target`, `breakpoint` and `watch` schemas of
//! `src/raddbg/raddbg.mdesk`, and
//! `RD_CmdKind_ToggleBreakpoint` and `RD_CmdKind_RelocateCfg` of
//! `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools). Paths are kept as the file gives
//! them; those put in the project's folder are made relative to it. The
//! exception filters are the reference's `win32_*` settings, at the top
//! level; a target's `console` (#329) and `launch_arguments` (#551) are
//! RIPTIDE's, and its `environment` is one text to edit (`environment.zig`).

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const environment = @import("environment.zig");
const path_maps = @import("path_maps.zig");
const settings_text = @import("../ide/settings_text.zig");
const step_past = @import("step_past.zig");
const type_views = @import("type_views.zig");
const exception_codes = @import("../debug/engine/exception_codes.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const path = std.Io.Dir.path;

/// A program to debug; `target` of the reference.
pub const Target = struct {
    label: []const u8 = "",
    executable: []const u8 = "",
    arguments: []const u8 = "",
    working_directory: []const u8 = "",
    entry_point: []const u8 = "",
    /// RIPTIDE's (#329): where the program's console goes.
    console: Console = .output,
    /// `stdin_path`: the file the program reads as its standard input,
    /// from the working directory; none for its own. Not with `console:
    /// new`, whose window is its input.
    stdin_path: []const u8 = "",
    /// RIPTIDE's (#551): a JSON object of arguments a debug adapter's
    /// `launch` takes besides RIPTIDE's own, or in place of them.
    launch_arguments: []const u8 = "",
    /// The variables put over RIPTIDE's own, `NAME=value` each (#699); an
    /// `environment` of the target for each, as the reference's.
    environment: []const []const u8 = &.{},
    /// The programs it starts are debugged too, but those of 32 bits, as the
    /// reference's (#700).
    debug_subprocesses: bool = false,
    /// RIPTIDE's (#820): the gdb server, `HOST:PORT`, whose target runs
    /// `executable`, an ELF image: it is connected to, and nothing started.
    gdb: []const u8 = "",
    /// How far from its own addresses the image is loaded there.
    load_offset: u64 = 0,
    /// Launched by `run` with the other enabled ones; with none enabled, the
    /// only target is.
    enabled: bool = false,
};

/// A target's console (#329): a window of its own (`new`), none, or its
/// standard output and error in the Output view (`output`).
pub const Console = enum { new, none, output };

/// A place to stop: a file's line (`source_location`, `PATH:LINE:COLUMN`)
/// or an address expression (`address_location`); `breakpoint` of the
/// reference.
pub const Breakpoint = struct {
    label: []const u8 = "",
    file: []const u8 = "",
    /// 1-based; 0 for an address breakpoint. Where its text is now
    /// (`ide/debugger/text_lines.zig`).
    line: u32 = 0,
    column: u32 = 0,
    /// The line in the file as it is saved, which the project's file keeps;
    /// 0 for `line`.
    file_line: u32 = 0,
    /// Its place in the text of its open file, by number; 0 for none.
    anchor: u32 = 0,
    address: []const u8 = "",
    condition: []const u8 = "",
    enabled: bool = true,
    /// RIPTIDE's (#701): the hits it lets go by before it stops.
    ignore_hits: u32 = 0,
    /// RIPTIDE's (#701): what a hit writes to the Output view instead of
    /// stopping, each `{expression}` its value.
    log_message: []const u8 = "",
    /// With one of the three after it, a breakpoint on so many bytes at its
    /// address (0 for one), which the processor watches (#695).
    address_range_size: u32 = 0,
    break_on_write: bool = false,
    break_on_read: bool = false,
    break_on_execute: bool = false,
    /// RIPTIDE's (#871): it stops as a module of this name (`*` and `?` for
    /// any text) is loaded, or unloaded, and is on no code.
    module: []const u8 = "",
    module_unload: bool = false,
    /// Its hits since the launch; not kept in the file.
    hit_count: u64 = 0,
    /// Whether the last run found code for it; not kept in the file.
    bound: Bound = .unknown,
    /// Where it found none, what its file may be; not kept in the file.
    elsewhere: Elsewhere = .{},
};

/// The files of the last run's debug info that have the name of a
/// breakpoint's file, in other folders (#731), and the state of the debug
/// info they were looked for in (`DebugInfo.loadGen`).
pub const Elsewhere = struct { files: []const []const u8 = &.{}, gen: ?u64 = null };

/// Whether a breakpoint has code to stop at in the programs debugged (#698).
pub const Bound = enum { unknown, no, yes };

pub const Debugging = struct {
    arena: std.heap.ArenaAllocator,
    targets: std.ArrayList(Target) = .empty,
    breakpoints: std.ArrayList(Breakpoint) = .empty,
    /// Folders of debug info that are others here (`file_path_map`).
    path_maps: std.ArrayList(path_maps.PathMap) = .empty,
    /// What values of a type show (`type_view`).
    type_views: std.ArrayList(type_views.TypeView) = .empty,
    /// Whether the types of MSVC's C++ library have views.
    stl_type_views: bool = true,
    /// What Step Into goes past (`step_past`).
    steps_past: std.ArrayList(step_past.StepPast) = .empty,
    /// The Watch view's expressions, in order (`watch_expression`).
    watches: std.ArrayList([]const u8) = .empty,
    /// The exception codes whose first-chance exceptions stop the program,
    /// the reference's `win32_*` settings.
    exception_filters: exception_codes.Filters = exception_codes.defaults(),

    pub fn init(gpa: Allocator) Debugging {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Debugging) void {
        self.arena.deinit();
    }

    /// The targets, breakpoints and watches of config text's `root`.
    pub fn read(self: *Debugging, root: *const Node) Allocator.Error!void {
        const a = self.arena.allocator();
        var it = root.first;
        while (it) |n| : (it = n.next) {
            if (std.mem.eql(u8, n.string, "target")) {
                try self.targets.append(a, .{
                    .label = try field(a, n, "label"),
                    .executable = try field(a, n, "executable"),
                    .arguments = try field(a, n, "arguments"),
                    .working_directory = try field(a, n, "working_directory"),
                    .entry_point = try field(a, n, "entry_point"),
                    .console = std.meta.stringToEnum(Console, try field(a, n, "console")) orelse .output,
                    .stdin_path = try field(a, n, "stdin_path"),
                    .launch_arguments = try field(a, n, "launch_arguments"),
                    .environment = try environment.read(a, n),
                    .debug_subprocesses = settings_text.flag(try field(a, n, "debug_subprocesses")) orelse false,
                    .gdb = try field(a, n, "gdb"),
                    .load_offset = wide(try field(a, n, "load_offset")) orelse 0,
                    .enabled = settings_text.flag(try field(a, n, "enabled")) orelse false,
                });
            } else if (std.mem.eql(u8, n.string, "breakpoint")) {
                const loc = parseLocation(try field(a, n, "source_location"));
                try self.breakpoints.append(a, .{
                    .label = try field(a, n, "label"),
                    .file = loc.file,
                    .line = loc.line,
                    .file_line = loc.line,
                    .column = loc.column,
                    .address = try field(a, n, "address_location"),
                    .condition = try field(a, n, "condition"),
                    .ignore_hits = parse(try field(a, n, "ignore_hits")),
                    .log_message = try field(a, n, "log_message"),
                    .address_range_size = rangeSize(try field(a, n, "address_range_size")) orelse 0,
                    .break_on_write = settings_text.flag(try field(a, n, "break_on_write")) orelse false,
                    .break_on_read = settings_text.flag(try field(a, n, "break_on_read")) orelse false,
                    .break_on_execute = settings_text.flag(try field(a, n, "break_on_execute")) orelse false,
                    .module = try field(a, n, "module"),
                    .module_unload = settings_text.flag(try field(a, n, "module_unload")) orelse false,
                    .enabled = settings_text.flag(try field(a, n, "enabled")) orelse true,
                });
            } else if (std.mem.eql(u8, n.string, path_maps.setting)) {
                try self.path_maps.append(a, try path_maps.read(a, n));
            } else if (std.mem.eql(u8, n.string, type_views.setting)) {
                try self.type_views.append(a, try type_views.read(a, n));
            } else if (std.mem.eql(u8, n.string, type_views.stl_setting)) {
                self.stl_type_views = settings_text.flag(if (n.first) |c| c.string else "") orelse true;
            } else if (std.mem.eql(u8, n.string, step_past.setting)) {
                try self.steps_past.append(a, try step_past.read(a, n));
            } else if (std.mem.eql(u8, n.string, "watch_expression")) {
                try self.watches.append(a, try field(a, n, "expression"));
            } else if (exception_codes.indexOfSetting(n.string)) |i| {
                const v = if (n.first) |c| c.string else "";
                self.exception_filters.setValue(i, settings_text.flag(v) orelse exception_codes.kinds[i].default);
            }
        }
    }

    /// The targets, breakpoints and watches as config text.
    pub fn write(self: *const Debugging, arena: Allocator) Allocator.Error![]const u8 {
        var parts: std.ArrayList([]const u8) = .empty;
        for (self.targets.items) |t| {
            const n = try Node.new(arena, null, "target");
            try put(arena, n, "label", t.label);
            try put(arena, n, "executable", t.executable);
            try put(arena, n, "arguments", t.arguments);
            try put(arena, n, "working_directory", t.working_directory);
            try put(arena, n, "entry_point", t.entry_point);
            if (t.console != .output) try put(arena, n, "console", @tagName(t.console));
            try put(arena, n, "stdin_path", t.stdin_path);
            try put(arena, n, "launch_arguments", t.launch_arguments);
            for (t.environment) |v| try put(arena, n, "environment", v);
            if (t.debug_subprocesses) try put(arena, n, "debug_subprocesses", "1");
            try put(arena, n, "gdb", t.gdb);
            if (t.load_offset != 0) try put(arena, n, "load_offset", try arena.print("0x{x}", .{t.load_offset}));
            try put(arena, n, "enabled", if (t.enabled) "1" else "0");
            try parts.append(arena, try metadesk.text(arena, n));
        }
        for (self.breakpoints.items) |b| {
            const n = try Node.new(arena, null, "breakpoint");
            try put(arena, n, "label", b.label);
            if (b.file.len != 0 and b.line != 0) {
                try put(arena, n, "source_location", try arena.print("{s}:{d}:{d}", .{ b.file, if (b.file_line != 0) b.file_line else b.line, b.column }));
            }
            try put(arena, n, "address_location", b.address);
            try put(arena, n, "condition", b.condition);
            if (b.ignore_hits != 0) try put(arena, n, "ignore_hits", try arena.print("{d}", .{b.ignore_hits}));
            try put(arena, n, "log_message", b.log_message);
            if (b.address_range_size != 0) try put(arena, n, "address_range_size", try arena.print("{d}", .{b.address_range_size}));
            if (b.break_on_write) try put(arena, n, "break_on_write", "1");
            if (b.break_on_read) try put(arena, n, "break_on_read", "1");
            if (b.break_on_execute) try put(arena, n, "break_on_execute", "1");
            try put(arena, n, "module", b.module);
            if (b.module_unload) try put(arena, n, "module_unload", "1");
            if (!b.enabled) try put(arena, n, "enabled", "0");
            try parts.append(arena, try metadesk.text(arena, n));
        }
        for (self.path_maps.items) |m| try parts.append(arena, try path_maps.write(arena, m));
        for (self.type_views.items) |v| try parts.append(arena, try type_views.write(arena, v));
        if (!self.stl_type_views) try parts.append(arena, try settings_text.setting(arena, type_views.stl_setting, "0"));
        for (self.steps_past.items) |s| try parts.append(arena, try step_past.write(arena, s));
        for (self.watches.items) |w| {
            const n = try Node.new(arena, null, "watch_expression");
            try put(arena, n, "expression", w);
            try parts.append(arena, try metadesk.text(arena, n));
        }
        // the filters that differ from their defaults
        for (exception_codes.kinds, 0..) |k, i| {
            const on = self.exception_filters.isSet(i);
            if (on == k.default) continue;
            const n = try Node.new(arena, null, try arena.print("{s}{s}", .{ exception_codes.setting_prefix, k.name }));
            _ = try Node.new(arena, n, if (on) "1" else "0");
            try parts.append(arena, try metadesk.text(arena, n));
        }
        return std.mem.concat(arena, u8, parts.items);
    }

    /// The breakpoint on line `line` of `file` with no condition, by index;
    /// the files taken from `folder` where relative.
    pub fn findLine(self: *const Debugging, scratch: Allocator, folder: []const u8, file: []const u8, line: u32) Allocator.Error!?usize {
        const want = try normalized(scratch, folder, file);
        for (self.breakpoints.items, 0..) |b, i| {
            if (b.line != line or b.condition.len != 0 or b.file.len == 0) continue;
            if (std.mem.eql(u8, try normalized(scratch, folder, b.file), want)) return i;
        }
        return null;
    }

    /// `RD_CmdKind_ToggleBreakpoint` on a file's line: takes out the one
    /// there, else puts one there; whether one was put.
    pub fn toggleLine(self: *Debugging, scratch: Allocator, folder: []const u8, file: []const u8, line: u32, column: u32) Allocator.Error!bool {
        if (try self.findLine(scratch, folder, file, line)) |i| {
            _ = self.breakpoints.orderedRemove(i);
            return false;
        }
        const a = self.arena.allocator();
        try self.breakpoints.append(a, .{ .file = try a.dupe(u8, file), .line = line, .column = column });
        return true;
    }

    /// `RD_CmdKind_ToggleBreakpoint` on an address or a procedure's name.
    pub fn toggleAddress(self: *Debugging, expr: []const u8) Allocator.Error!bool {
        for (self.breakpoints.items, 0..) |b, i| {
            if (b.condition.len == 0 and std.mem.eql(u8, b.address, expr)) {
                _ = self.breakpoints.orderedRemove(i);
                return false;
            }
        }
        const a = self.arena.allocator();
        try self.breakpoints.append(a, .{ .address = try a.dupe(u8, expr) });
        return true;
    }

    /// `break_when_value_changes`: a breakpoint on the writes of `size` bytes
    /// at `address`.
    pub fn addWriteBreakpoint(self: *Debugging, address: []const u8, size: u32, label: []const u8) Allocator.Error!void {
        const a = self.arena.allocator();
        const b: Breakpoint = .{ .label = try a.dupe(u8, label), .address = try a.dupe(u8, address), .address_range_size = size, .break_on_write = true };
        try self.breakpoints.append(a, b);
    }

    /// A breakpoint on the loads of the modules `pattern` names; false where
    /// one is there.
    pub fn addModuleBreakpoint(self: *Debugging, pattern: []const u8) Allocator.Error!bool {
        for (self.breakpoints.items) |b| if (!b.module_unload and std.mem.eql(u8, b.module, pattern)) return false;
        const a = self.arena.allocator();
        try self.breakpoints.append(a, .{ .module = try a.dupe(u8, pattern) });
        return true;
    }

    /// A watch's expression edited: watch `i` given `text`, or a new one
    /// put after the others where `i` is past them and `text` is not empty,
    /// as the reference commits an edited watch row.
    pub fn setWatch(self: *Debugging, i: usize, text: []const u8) Allocator.Error!void {
        const a = self.arena.allocator();
        if (i < self.watches.items.len) {
            self.watches.items[i] = try a.dupe(u8, text);
        } else if (text.len != 0) try self.watches.append(a, try a.dupe(u8, text));
    }

    /// Takes watch `i` out, where there is one.
    pub fn removeWatch(self: *Debugging, i: usize) void {
        if (i < self.watches.items.len) _ = self.watches.orderedRemove(i);
    }

    /// `enable_cfg` and `disable_cfg` on breakpoint or target `i`.
    pub fn setEnabled(self: *Debugging, entry: Entry, i: usize, on: bool) void {
        switch (entry) {
            .breakpoint => if (i < self.breakpoints.items.len) {
                self.breakpoints.items[i].enabled = on;
            },
            .target => if (i < self.targets.items.len) {
                self.targets.items[i].enabled = on;
            },
            .path_map => {},
        }
    }

    /// `remove_cfg` on entry `i`.
    pub fn remove(self: *Debugging, entry: Entry, i: usize) void {
        switch (entry) {
            .breakpoint => if (i < self.breakpoints.items.len) {
                _ = self.breakpoints.orderedRemove(i);
            },
            .target => if (i < self.targets.items.len) {
                _ = self.targets.orderedRemove(i);
            },
            .path_map => if (i < self.path_maps.items.len) {
                _ = self.path_maps.orderedRemove(i);
            },
        }
    }

    /// `add_target`: a target of `executable` run in `working_directory`,
    /// then `select_target` on it: the only one enabled.
    pub fn addTarget(self: *Debugging, executable: []const u8, working_directory: []const u8) Allocator.Error!void {
        const a = self.arena.allocator();
        const t: Target = .{ .executable = try a.dupe(u8, executable), .working_directory = try a.dupe(u8, working_directory), .enabled = true };
        for (self.targets.items) |*o| o.enabled = false;
        try self.targets.append(a, t);
    }

    /// Entry `i`'s field `name` given `text`, as the
    /// reference commits a settings value; whether it has that field.
    pub fn setField(self: *Debugging, entry: Entry, i: usize, name: []const u8, text: []const u8) Allocator.Error!bool {
        const a = self.arena.allocator();
        const eql = std.mem.eql;
        switch (entry) {
            .path_map => return i < self.path_maps.items.len and try path_maps.setField(a, &self.path_maps.items[i], name, text),
            .target => {
                if (i >= self.targets.items.len) return false;
                const t = &self.targets.items[i];
                const slot = if (eql(u8, name, "label"))
                    &t.label
                else if (eql(u8, name, "executable"))
                    &t.executable
                else if (eql(u8, name, "arguments"))
                    &t.arguments
                else if (eql(u8, name, "working_directory"))
                    &t.working_directory
                else if (eql(u8, name, "entry_point"))
                    &t.entry_point
                else if (eql(u8, name, "stdin_path"))
                    &t.stdin_path
                else if (eql(u8, name, "launch_arguments"))
                    &t.launch_arguments
                else if (eql(u8, name, "gdb"))
                    &t.gdb
                else if (eql(u8, name, "load_offset")) {
                    t.load_offset = wide(text) orelse return false;
                    return true;
                } else if (eql(u8, name, "console")) {
                    t.console = std.meta.stringToEnum(Console, std.mem.trim(u8, text, " \t")) orelse return false;
                    return true;
                } else if (eql(u8, name, "debug_subprocesses")) {
                    t.debug_subprocesses = settings_text.flag(text) orelse return false;
                    return true;
                } else if (eql(u8, name, "environment")) {
                    t.environment = try environment.parse(a, text) orelse return false;
                    return true;
                } else return false;
                slot.* = try a.dupe(u8, text);
            },
            .breakpoint => {
                if (i >= self.breakpoints.items.len) return false;
                const b = &self.breakpoints.items[i];
                if (eql(u8, name, "source_location")) {
                    const loc = parseLocation(try a.dupe(u8, text));
                    b.file = loc.file;
                    b.line = loc.line;
                    b.column = loc.column;
                    b.file_line = 0;
                    b.anchor = 0;
                    b.bound = .unknown;
                    b.elsewhere = .{};
                    return true;
                }
                if (eql(u8, name, "ignore_hits")) {
                    const t = std.mem.trim(u8, text, " \t");
                    b.ignore_hits = if (t.len == 0) 0 else std.fmt.parseInt(u32, t, 10) catch return false;
                    return true;
                }
                if (eql(u8, name, "address_range_size")) {
                    b.address_range_size = rangeSize(text) orelse return false;
                    return true;
                }
                inline for (.{ "break_on_write", "break_on_read", "break_on_execute", "module_unload" }) |f| if (eql(u8, name, f)) {
                    @field(b, f) = settings_text.flag(text) orelse return false;
                    return true;
                };
                const slot = if (eql(u8, name, "label"))
                    &b.label
                else if (eql(u8, name, "address_location"))
                    &b.address
                else if (eql(u8, name, "condition"))
                    &b.condition
                else if (eql(u8, name, "module"))
                    &b.module
                else if (eql(u8, name, "log_message"))
                    &b.log_message
                else
                    return false;
                slot.* = try a.dupe(u8, text);
            },
        }
        return true;
    }

    /// Every breakpoint's hits back to none, as a new launch has them.
    pub fn resetHits(self: *Debugging) void {
        for (self.breakpoints.items) |*b| {
            b.hit_count = 0;
            b.bound = .unknown;
            b.elsewhere = .{};
        }
    }
};

/// The kinds of entries the debugger's views change.
pub const Entry = enum { breakpoint, target, path_map };

/// A `source_location`: `PATH:LINE:COLUMN`, or `PATH:LINE`; no line where
/// it ends in neither.
pub const Location = struct { file: []const u8 = "", line: u32 = 0, column: u32 = 0 };

pub fn parseLocation(s: []const u8) Location {
    const last = number(s) orelse return .{ .file = s };
    const before = s[0 .. s.len - last.len - 1];
    if (number(before)) |line| {
        return .{ .file = before[0 .. before.len - line.len - 1], .line = parse(line), .column = parse(last) };
    }
    return .{ .file = before, .line = parse(last) };
}

/// The digits after the last colon of `s`, if that is all there is after it.
fn number(s: []const u8) ?[]const u8 {
    const i = std.mem.findScalarLast(u8, s, ':') orelse return null;
    // a drive letter's colon is not a line's
    if (i < 2) return null;
    const digits = s[i + 1 ..];
    if (digits.len == 0) return null;
    for (digits) |c| if (!std.ascii.isDigit(c)) return null;
    return digits;
}

/// An `address_range_size`: what the processor watches, or none.
fn rangeSize(s: []const u8) ?u32 {
    const t = std.mem.trim(u8, s, " \t");
    if (t.len == 0) return 0;
    const n = std.fmt.parseInt(u32, t, 10) catch return null;
    return switch (n) {
        0, 1, 2, 4, 8 => n,
        else => null,
    };
}

/// A number of 64 bits, in decimal or as `0x...`; 0 for none.
fn wide(s: []const u8) ?u64 {
    const t = std.mem.trim(u8, s, " \t");
    return if (t.len == 0) 0 else std.fmt.parseInt(u64, t, 0) catch null;
}

fn parse(s: []const u8) u32 {
    return std.fmt.parseInt(u32, s, 10) catch 0;
}

fn field(arena: Allocator, n: *const Node, name: []const u8) Allocator.Error![]const u8 {
    return try settings_text.value(arena, n, name) orelse "";
}

fn put(arena: Allocator, parent: *Node, name: []const u8, v: []const u8) Allocator.Error!void {
    if (v.len == 0) return;
    const n = try Node.new(arena, parent, name);
    _ = try Node.new(arena, n, v);
}

/// `p` resolved, in lower case with forward slashes, to compare paths;
/// taken from `folder` unless absolute.
pub fn normalized(arena: Allocator, folder: []const u8, p: []const u8) Allocator.Error![]const u8 {
    const r = if (path.isAbsolute(p) or folder.len == 0) try path.resolveAlloc(arena, &.{p}) else try path.resolveAlloc(arena, &.{ folder, p });
    for (r) |*c| c.* = if (c.* == '\\') '/' else std.ascii.toLower(c.*);
    return r;
}

/// `p` taken from `folder` unless absolute, in `arena`.
pub fn absolute(arena: Allocator, folder: []const u8, p: []const u8) Allocator.Error![]const u8 {
    if (p.len == 0 or path.isAbsolute(p) or folder.len == 0) return p;
    return path.resolveAlloc(arena, &.{ folder, p });
}

/// `p` relative to `folder` when it is in it, with forward slashes, as the
/// project file keeps paths.
pub fn relative(arena: Allocator, folder: []const u8, p: []const u8) Allocator.Error![]const u8 {
    if (p.len == 0 or folder.len == 0 or !path.isAbsolute(p)) return p;
    const full = try normalized(arena, "", p);
    const base = std.mem.trimEnd(u8, try normalized(arena, "", folder), "/");
    if (full.len <= base.len + 1 or !std.mem.startsWith(u8, full, base) or full[base.len] != '/') return p;
    // the file's own case, from the original
    const resolved = try path.resolveAlloc(arena, &.{p});
    const rel = resolved[base.len + 1 ..];
    for (rel) |*c| {
        if (c.* == '\\') c.* = '/';
    }
    return rel;
}
