//! The debugger's commands through a debug adapter (#261), where the
//! project's `debug_adapter` setting names one: a session of it
//! (`debug.dap.Session`) is started for the first target to launch, run,
//! stepped, halted and ended by the same commands, given the project's
//! breakpoints and watches, and what it says kept as the engine's events
//! are (`Debugger.apply`): the stopped thread's call stack, its threads and
//! modules for the lists. RIPTIDE's own engine stays the default (#6).

const std = @import("std");
const dap_types = @import("rstd").dap.types;
const debug = @import("../../debug/__root__.zig");
const project = @import("../../project/__root__.zig");
const Debugger = @import("Debugger.zig");
const frames = @import("frames.zig");
const snapshot = @import("snapshot.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Session = debug.dap.Session;
const Event = debug.engine.Event;
const Handle = debug.engine.Handle;

/// What the debugger keeps of its session.
pub const Link = struct {
    gpa: Allocator,
    session: ?*Session = null,
    /// A launch waits for the session to end: with a stop at the entry
    /// point where true.
    relaunch: ?bool = null,
    /// The processes, threads and modules listed, in `arena`.
    arena: std.heap.ArenaAllocator,

    pub fn init(gpa: Allocator) Link {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(self: *Link) void {
        if (self.session) |s| s.finish();
        self.arena.deinit();
    }
};

/// The command line of the project's adapter; empty for none.
fn setting(fr: *const Frame) []const u8 {
    const p = if (fr.projects.current) |*p| p else return "";
    return std.mem.trim(u8, p.settings.debug_adapter, " \t");
}

/// Whether the debugger goes through an adapter: a session of one goes on,
/// or one is set and the engine debugs nothing.
pub fn inUse(fr: *const Frame) bool {
    return fr.debugger.dap.session != null or (setting(fr).len != 0 and !fr.debugger.active());
}

/// The session's events since the last call, in `arena`, kept as the
/// engine's are; the session freed once it has ended.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error![]const Event {
    const d = &fr.debugger;
    const s = d.dap.session orelse return &.{};
    const evs = try s.poll(arena);
    try d.apply(evs);
    try fillStack(d, s);
    try listEntities(d, s);
    if (s.state == .ended) {
        s.finish();
        d.dap.session = null;
        d.entities = &.{};
        _ = d.dap.arena.reset(.retain_capacity);
        d.tables.evaluator.invalidate();
        if (d.dap.relaunch) |into| try d.push(if (into) .launch_and_step_into else .launch_and_run);
        d.dap.relaunch = null;
    }
    return evs;
}

/// The commands queued, done through the session; the project's
/// breakpoints, watches and the views' thread and frame given to it.
pub fn tick(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    var i: usize = 0;
    while (i < d.cmds.items.len) : (i += 1) try run(fr, arena, d.cmds.items[i]);
    d.cmds.clearRetainingCapacity();
    d.deferred.clearRetainingCapacity();
    const s = d.dap.session orelse return;
    try s.setBreakpoints(try breakpointsOf(fr, arena));
    if (fr.projects.current) |*p| try s.setWatches(p.settings.debugging.watches.items);
    if (d.stopped) |st| if (Session.threadOf(st.thread)) |t| try s.selectThread(t);
    if (d.stack.done) try s.selectFrame(d.stack.selected);
}

/// The session, where it has not begun to end.
fn live(d: *Debugger) ?*Session {
    const s = d.dap.session orelse return null;
    return if (s.state == .ending or s.state == .ended) null else s;
}

fn run(fr: *Frame, arena: Allocator, cmd: Debugger.Cmd) Allocator.Error!void {
    const d = &fr.debugger;
    switch (cmd) {
        .launch_and_run, .launch_and_step_into => try launch(fr, arena, cmd == .launch_and_step_into),
        // again while it ends: the adapter itself is ended
        .kill_all => if (d.dap.session) |s| try s.kill(),
        .run => if (live(d)) |s| try s.continueRun() else try launch(fr, arena, false),
        .@"continue" => if (live(d)) |s| try s.continueRun(),
        .restart => if (live(d)) |s| {
            d.dap.relaunch = false;
            try s.kill();
        } else try launch(fr, arena, false),
        .halt => if (live(d)) |s| try s.pause(),
        .soft_halt_refresh => {},
        .step_into, .step_over => if (live(d)) |s| {
            try s.step(if (cmd == .step_into) .into else .over, d.prefer_disasm);
        } else try launch(fr, arena, true),
        .step_into_inst => if (live(d)) |s| try s.step(.into, true),
        .step_over_inst => if (live(d)) |s| try s.step(.over, true),
        .step_into_line => if (live(d)) |s| try s.step(.into, false),
        .step_over_line => if (live(d)) |s| try s.step(.over, false),
        .step_out, .step_to_exit => if (live(d)) |s| try s.step(.out, false),
    }
}

/// Starts a session of the adapter for the first target to launch; one
/// that is ending is waited for.
fn launch(fr: *Frame, arena: Allocator, into: bool) Allocator.Error!void {
    const d = &fr.debugger;
    if (d.dap.session) |s| {
        if (s.state == .ending) d.dap.relaunch = into;
        return;
    }
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else return;
    const list = Debugger.launchable(p.settings.debugging.targets.items);
    const t = for (list) |t| {
        if (t.enabled) break t;
    } else if (list.len != 0) list[0] else return fr.setStatus("No target to run: add one (Add Target), or enable one in Targets");
    const root = try fr.projects.absolute(arena, io, p.root);
    var argv: std.ArrayList([]const u8) = .empty;
    try Debugger.splitArgs(arena, &argv, setting(fr));
    if (argv.items.len == 0) return;
    for (argv.items) |*x| x.* = unquoted(x.*);
    // a path of the project's, else a program on `PATH`
    if (std.mem.findAny(u8, argv.items[0], "/\\") != null) argv.items[0] = try project.debugging.absolute(arena, root, argv.items[0]);
    var args: std.ArrayList([]const u8) = .empty;
    try Debugger.splitArgs(arena, &args, std.mem.trim(u8, t.arguments, " \t"));
    const wd = std.mem.trim(u8, t.working_directory, " \t");
    d.launch_error.clearRetainingCapacity();
    d.dap.relaunch = null;
    d.dap.session = Session.start(d.gpa, io, argv.items, root, .{
        .program = try project.debugging.absolute(arena, root, std.mem.trim(u8, t.executable, " \t")),
        .args = args.items,
        .cwd = if (wd.len != 0) try project.debugging.absolute(arena, root, wd) else root,
        .stop_on_entry = into,
        .extra = t.launch_arguments,
    }, fr.projects.process_options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadExtraArguments => return fr.setStatus("Not started: the target's launch_arguments are not a JSON object"),
        else => return fr.setStatus("The debug adapter was not started: no thread could be started for it"),
    };
}

/// `text` without the quotes around it.
fn unquoted(text: []const u8) []const u8 {
    if (text.len >= 2 and text[0] == '"' and text[text.len - 1] == '"') return text[1 .. text.len - 1];
    return text;
}

/// The project's enabled breakpoints, by their numbers from 1, their files
/// absolute; one at an address that is no number is on a function.
fn breakpointsOf(fr: *Frame, arena: Allocator) Allocator.Error![]const Session.Breakpoint {
    const p = if (fr.projects.current) |*p| p else return &.{};
    var out: std.ArrayList(Session.Breakpoint) = .empty;
    for (p.settings.debugging.breakpoints.items, 0..) |b, i| {
        if (!b.enabled) continue;
        try out.append(arena, .{
            .file = if (b.file.len != 0) try project.debugging.absolute(arena, p.root, b.file) else "",
            .line = b.line,
            .function = if (b.file.len == 0) std.mem.trim(u8, b.address, " \t") else "",
            .condition = b.condition,
            .number = i + 1,
        });
    }
    return out.items;
}

/// The stopped thread's call stack, once the session has it, as the
/// engine's frames; its first frame's line gone to after a stop.
fn fillStack(d: *Debugger, s: *Session) Allocator.Error!void {
    const st = &(d.stopped orelse return);
    if (d.stack.done or !s.framesReady()) return;
    if (Session.threadOf(st.thread) != s.frames_thread) return;
    const a = d.stack.arena.allocator();
    const rows = try a.alloc(frames.Row, s.frames.len);
    for (rows, s.frames) |*r, f| {
        const vaddr = if (f.instruction_pointer) |ip| dap_types.address(ip) orelse 0 else 0;
        var regs = std.mem.zeroes(frames.RegBlock);
        regs.rip = vaddr;
        r.* = .{
            .place = .{
                .file = if (f.source) |src| try a.dupe(u8, src.path) else "",
                .line = if (f.source != null) std.math.cast(u32, f.line) orelse 0 else 0,
                .procedure = try a.dupe(u8, f.name),
                .module = try a.dupe(u8, moduleName(s, f.module)),
            },
            .vaddr = vaddr,
            .regs = regs,
        };
    }
    d.stack.rows = rows;
    d.stack.done = true;
    d.stack.selected = 0;
    d.tables.evaluator.invalidate();
    if (rows.len != 0) st.vaddr = rows[0].vaddr;
    if (!d.place_pending) return;
    d.place_pending = false;
    if (rows.len == 0 or rows[0].place.line == 0) {
        d.place_quiet = false;
        return;
    }
    const sa = d.stop_arena.allocator();
    const top = rows[0].place;
    st.place = .{ .file = try sa.dupe(u8, top.file), .line = top.line, .procedure = try sa.dupe(u8, top.procedure), .module = try sa.dupe(u8, top.module) };
    d.place_new = true;
}

/// The name of the module the adapter calls `id`.
fn moduleName(s: *const Session, id: ?dap_types.ModuleId) []const u8 {
    const want = id orelse return "";
    for (s.modules.items) |m| if (m.id.eql(want)) return m.name;
    return switch (want) {
        .string => |t| t,
        .number => "",
    };
}

/// The handle the lists name module `i` by.
fn moduleHandle(i: usize) Handle {
    return .{ .index = @intCast(i + 1), .gen = 3 };
}

/// The debuggee, its threads and modules, as the lists show them.
fn listEntities(d: *Debugger, s: *const Session) Allocator.Error!void {
    _ = d.dap.arena.reset(.retain_capacity);
    d.entities = &.{};
    if (!s.begun or s.finished) return;
    const a = d.dap.arena.allocator();
    const p = Session.process_handle;
    var out: std.ArrayList(snapshot.Entity) = .empty;
    try out.append(a, .{ .schema = .process, .handle = p, .process = p, .name = std.Io.Dir.path.basename(s.program) });
    for (s.threads) |t| try out.append(a, .{ .schema = .thread, .handle = Session.threadHandle(t.id), .process = p, .os_id = @bitCast(t.id), .name = t.name });
    for (s.modules.items, 0..) |m, i| try out.append(a, .{
        .schema = .module,
        .handle = moduleHandle(i),
        .process = p,
        .name = m.path orelse m.name,
        .dbg_path = m.symbol_file orelse "",
        .dbg_state = symbolState(m.symbol_status),
    });
    d.entities = out.items;
}

/// A module's debug info, as the adapter's words for it say.
fn symbolState(status: ?[]const u8) debug.info.DebugInfo.LoadState {
    const text = status orelse return .closed;
    if (std.ascii.findIgnoreCase(text, "not") != null or std.ascii.findIgnoreCase(text, "no ") != null) return .missing;
    if (std.ascii.findIgnoreCase(text, "loaded") != null) return .loaded;
    return .closed;
}
