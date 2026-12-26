//! A debug adapter for the tests, built by `zig build test`: it debugs no
//! program, but answers as an adapter would of one whose `main` is at line
//! 10 of the launched program's `main.c`, or of the file of the first
//! breakpoint. After `configurationDone` the program stops at its entry
//! where asked, else at the first breakpoint, else it writes a line and
//! exits with code 3; continued, it goes on to the next breakpoint of that
//! file, then to the one at an address, which is on line 18. It has two threads; a frame
//! of `main` and one of `start`; scopes of locals (`x` = 3, and `p`, a
//! struct of two), registers (`rip`) and globals, said to be expensive; it
//! evaluates `x`, `x + 1`, `&p` (0x140001020), `p` and `&(x)` (0x140001018), and sets `x` to a number. A step goes a
//! line on, and a jump to a line up to 20. Its memory is one page, at
//! 0x140001000, whose code is a few instructions at 0x140001010. A program named
//! `missing.exe` cannot be launched, and with the argument `--crash` the
//! adapter ends as it is launched, saying so to standard error; with `--env`
//! it writes the variable lldb-dap is started with; with `--stuck` it does not answer
//! `terminate` and `disconnect`; with `--runs` the program runs until it is
//! paused, at line 10, whatever its breakpoints; with `--x86` it is one of 32
//! bits. With `--lldb` or `--gdb` it
//! says a pause as those do on Windows: the first as an exception of a third
//! thread, whose frame's source is no file, as it says the stop at the entry, the second as "stopped", and a
//! crash, once continued, as "signal"; the second names its module by path. Attached to a process, whose ID 13 is
//! refused, it runs until it is paused; let go, it writes that, and ended,
//! that too; a launched program let go is said as well. It writes `launch`'s
//! `greeting`, says an event no client knows when it starts, and a module.
//! A crash dump, `attach`'s `coreFile`, is stopped in `main` and does not run.
//! Started with the argument `--no-dll`, it ends at once as Windows ends a
//! program that lacks a DLL.

const std = @import("std");
const dap = @import("rstd").dap;

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Value = std.json.Value;
const types = dap.types;

const Fake = struct {
    gpa: Allocator,
    io: Io,
    out: Io.File,
    seq: i64 = 1,
    /// `LLDB_USE_LLDB_SERVER` in its environment.
    variable: []const u8 = "not set",
    program: []u8 = &.{},
    file: []u8 = &.{},
    line: u64 = 10,
    stop_on_entry: bool = false,
    x: i64 = 3,
    page: [4096]u8 = blk: {
        var p: [4096]u8 = @splat(0xcc);
        // push rbp; mov rbp, rsp; mov eax, 3; pop rbp; ret
        @memcpy(p[0x10..0x1b], &[_]u8{ 0x55, 0x48, 0x89, 0xe5, 0xb8, 3, 0, 0, 0, 0x5d, 0xc3 });
        break :blk p;
    },
    /// The breakpoints of `file`, and the one at an address, if any.
    bps: std.ArrayList(Bp) = .empty,
    at_address: ?i64 = null,
    /// The breakpoint stopped at.
    hit: i64 = 0,
    next_bp: i64 = 100,
    stuck: bool = false,
    runs: bool = false,
    bits: u32 = 64,
    words: enum { protocol, lldb, gdb } = .protocol,
    attached: bool = false,
    paused: bool = false,

    const Bp = struct { id: i64, verified: bool = true, line: u64 };

    const page_at = 0x140001000;

    /// The part of the page from the address asked for; null outside it.
    fn memoryAt(self: *Fake, args: ?Value) ?[]u8 {
        const v = types.address(types.optString(args, "memoryReference") orelse "") orelse return null;
        const at: i64 = @as(i64, @intCast(v)) + (types.optInt(args, "offset") orelse 0);
        if (at < page_at or at >= page_at + self.page.len) return null;
        return self.page[@intCast(at - page_at)..];
    }

    fn newBp(self: *Fake) i64 {
        defer self.next_bp += 1;
        return self.next_bp;
    }

    /// Goes on to the first breakpoint from line `from`, else to the end.
    fn goOn(self: *Fake, from: u64) !void {
        if (self.words == .gdb and self.paused) return self.stop("signal");
        if (self.runs) return;
        var next: ?Bp = null;
        for (self.bps.items) |b| if (b.line >= from and b.line < (if (next) |n| n.line else std.math.maxInt(u64))) {
            next = b;
        };
        if (next) |b| {
            self.line = b.line;
            self.hit = b.id;
            return self.stop("breakpoint");
        }
        if (self.at_address) |id| if (from <= 18) {
            self.line = 18;
            self.hit = id;
            return self.stop("instruction breakpoint");
        };
        try self.exit();
    }

    fn send(self: *Fake, body: []u8) !void {
        defer self.gpa.free(body);
        const framed = try dap.base.frame(self.gpa, body);
        defer self.gpa.free(framed);
        try self.out.writeStreamingAll(self.io, framed);
    }

    fn nextSeq(self: *Fake) i64 {
        defer self.seq += 1;
        return self.seq;
    }

    fn respond(self: *Fake, req: i64, command: []const u8, body: anytype) !void {
        try self.send(try dap.messages.response(self.gpa, self.nextSeq(), req, command, body));
    }

    fn fail(self: *Fake, req: i64, command: []const u8, message: []const u8) !void {
        try self.send(try dap.messages.errorResponse(self.gpa, self.nextSeq(), req, command, message));
    }

    fn event(self: *Fake, name: []const u8, body: anytype) !void {
        try self.send(try dap.messages.event(self.gpa, self.nextSeq(), name, body));
    }

    fn stop(self: *Fake, reason: []const u8) !void {
        const hits: []const i64 = if (std.mem.endsWith(u8, reason, "breakpoint")) &.{self.hit} else &.{};
        try self.event("stopped", .{ .reason = reason, .threadId = 1, .allThreadsStopped = true, .hitBreakpointIds = hits });
    }

    fn exit(self: *Fake) !void {
        try self.event("output", .{ .category = "stdout", .output = "bye\n" });
        try self.event("exited", .{ .exitCode = 3 });
        try self.event("terminated", null);
    }

    /// Handles one request; false when the adapter is to end.
    fn handle(self: *Fake, arena: Allocator, body: []const u8) !bool {
        const r = switch (try dap.messages.parse(arena, body)) {
            .request => |r| r,
            else => return true,
        };
        const args = r.arguments;
        const cmd = r.command;
        if (eq(cmd, "initialize")) {
            try self.respond(r.seq, cmd, .{ .supportsConfigurationDoneRequest = true, .supportsFunctionBreakpoints = true, .supportsInstructionBreakpoints = true, .supportsTerminateRequest = true, .supportTerminateDebuggee = true, .supportsSetVariable = true, .supportsSetExpression = true, .supportsGotoTargetsRequest = true, .supportsRestartFrame = true, .supportsStepInTargetsRequest = true, .supportsEvaluateForHovers = true, .supportsReadMemoryRequest = true, .supportsWriteMemoryRequest = true });
            try self.event("progressStart", .{ .progressId = "p", .title = "Loading" });
            try self.event("initialized", null);
        } else if (eq(cmd, "launch")) {
            const program = types.optString(args, "program") orelse "";
            if (eq(std.Io.Dir.path.basename(program), "missing.exe")) {
                try self.fail(r.seq, cmd, "There is no such program.");
                return true;
            }
            for (try types.list(args, "args")) |a| if (a == .string and eq(a.string, "--crash")) {
                try Io.File.stderr().writeStreamingAll(self.io, "Loading.\nIt went wrong.\r\n\n");
                return false;
            };
            for (try types.list(args, "args")) |a| if (a == .string and eq(a.string, "--env")) {
                try self.event("output", .{ .category = "stdout", .output = self.variable });
            };
            for (try types.list(args, "args")) |a| if (a == .string and eq(a.string, "--stuck")) {
                self.stuck = true;
            };
            for (try types.list(args, "args")) |a| if (a == .string and eq(a.string, "--runs")) {
                self.runs = true;
            };
            for (try types.list(args, "args")) |a| if (a == .string and eq(a.string, "--x86")) {
                self.bits = 32;
            };
            for (try types.list(args, "args")) |a| if (a == .string and (eq(a.string, "--lldb") or eq(a.string, "--gdb"))) {
                self.words = if (eq(a.string, "--gdb")) .gdb else .lldb;
                self.runs = true;
            };
            self.program = try self.gpa.dupe(u8, program);
            const dir = std.Io.Dir.path.dirname(program) orelse ".";
            if (self.file.len == 0) self.file = try std.Io.Dir.path.join(self.gpa, &.{ dir, "main.c" });
            self.stop_on_entry = if (types.get(args, "stopOnEntry")) |b| b == .bool and b.bool else false;
            // an argument of its own, from the target's setting
            if (types.optString(args, "greeting")) |g| try self.event("output", .{ .category = "stdout", .output = g });
            try self.respond(r.seq, cmd, null);
            try self.event("module", .{ .reason = "new", .module = .{ .id = 1, .name = if (self.words == .gdb) program else std.Io.Dir.path.basename(program), .path = program, .symbolStatus = "Symbols loaded." } });
        } else if (eq(cmd, "attach")) {
            if (types.optInt(args, "pid") == 13) {
                try self.fail(r.seq, cmd, "Access is denied.");
                return true;
            }
            if (types.optString(args, "coreFile")) |path| {
                self.program = try self.gpa.dupe(u8, path);
                self.file = try std.Io.Dir.path.join(self.gpa, &.{ std.Io.Dir.path.dirname(path) orelse ".", "main.c" });
                self.stop_on_entry = true;
            }
            self.attached = true;
            try self.respond(r.seq, cmd, null);
        } else if (eq(cmd, "setBreakpoints")) {
            const path = types.optString(types.get(args, "source"), "path") orelse "";
            const list = try types.list(args, "breakpoints");
            const out = try arena.alloc(Bp, list.len);
            for (list, out) |b, *o| o.* = .{ .id = self.newBp(), .line = @intCast(types.optInt(b, "line") orelse 0) };
            if (out.len != 0 and self.bps.items.len == 0) {
                self.gpa.free(self.file);
                self.file = try self.gpa.dupe(u8, path);
            }
            if (eq(path, self.file)) {
                self.bps.clearRetainingCapacity();
                try self.bps.appendSlice(self.gpa, out);
            }
            try self.respond(r.seq, cmd, .{ .breakpoints = out });
        } else if (eq(cmd, "setFunctionBreakpoints")) {
            try self.respond(r.seq, cmd, .{ .breakpoints = &[_]struct { verified: bool }{} });
        } else if (eq(cmd, "setInstructionBreakpoints")) {
            const n = (try types.list(args, "breakpoints")).len;
            self.at_address = if (n != 0) self.newBp() else null;
            const got: []const Bp = if (self.at_address) |id| &.{.{ .id = id, .line = 18 }} else &.{};
            try self.respond(r.seq, cmd, .{ .breakpoints = got });
        } else if (eq(cmd, "readMemory")) {
            const count: usize = @intCast(types.optInt(args, "count") orelse 0);
            const all = self.memoryAt(args) orelse &.{};
            const part = all[0..@min(all.len, count)];
            const enc = std.base64.standard.Encoder;
            const text = enc.encode(try arena.alloc(u8, enc.calcSize(part.len)), part);
            try self.respond(r.seq, cmd, .{ .address = types.optString(args, "memoryReference") orelse "", .unreadableBytes = count - part.len, .data = text });
        } else if (eq(cmd, "writeMemory")) {
            const text = types.optString(args, "data") orelse "";
            const dec = std.base64.standard.Decoder;
            const data = try arena.alloc(u8, try dec.calcSizeForSlice(text));
            try dec.decode(data, text);
            const to: []u8 = self.memoryAt(args) orelse &.{};
            if (to.len < data.len) {
                try self.fail(r.seq, cmd, "There is no memory there.");
                return true;
            }
            @memcpy(to[0..data.len], data);
            try self.respond(r.seq, cmd, .{ .bytesWritten = data.len });
        } else if (eq(cmd, "gotoTargets")) {
            const line = types.optInt(args, "line") orelse 0;
            const T = struct { id: i64, label: []const u8, line: i64 };
            const got: []const T = if (line <= 20) &.{ .{ .id = 1, .label = "elsewhere", .line = 1 }, .{ .id = line, .label = "main", .line = line } } else &.{};
            try self.respond(r.seq, cmd, .{ .targets = got });
        } else if (eq(cmd, "goto")) {
            try self.respond(r.seq, cmd, null);
            self.line = @intCast(types.optInt(args, "targetId") orelse 0);
            try self.stop("goto");
        } else if (eq(cmd, "restartFrame")) {
            if (types.optInt(args, "frameId") != 1010) {
                try self.fail(r.seq, cmd, "This frame cannot be restarted.");
                return true;
            }
            try self.respond(r.seq, cmd, null);
            self.line = 10;
            try self.stop("restart");
        } else if (eq(cmd, "setVariable") or eq(cmd, "setExpression")) {
            const name = types.optString(args, "name") orelse types.optString(args, "expression") orelse "";
            const n = std.fmt.parseInt(i64, types.optString(args, "value") orelse "", 10) catch null;
            if (n == null or !eq(name, "x") or (types.optInt(args, "variablesReference") orelse 10) != 10) {
                try self.fail(r.seq, cmd, "Cannot set this.");
                return true;
            }
            self.x = n orelse 0;
            try self.respond(r.seq, cmd, .{ .value = try arena.print("{d}", .{self.x}), .type = "int" });
        } else if (eq(cmd, "configurationDone")) {
            try self.respond(r.seq, cmd, null);
            if (!self.attached) try self.event("process", .{ .name = self.program, .systemProcessId = 4242, .startMethod = "launch", .pointerSize = self.bits });
            if (self.stop_on_entry and self.words == .lldb) {
                try self.event("stopped", .{ .reason = "exception", .description = "Exception 0x80000003 encountered at address 0x7ff800001000", .threadId = 1, .allThreadsStopped = true });
            } else if (self.stop_on_entry) {
                try self.stop("entry");
            } else if (!self.attached) try self.goOn(10);
        } else if (eq(cmd, "threads")) {
            const T = struct { id: i64, name: []const u8 };
            try self.respond(r.seq, cmd, .{ .threads = &[_]T{ .{ .id = 1, .name = "main" }, .{ .id = 2, .name = "worker" } } });
        } else if (eq(cmd, "stackTrace")) {
            const thread = types.optInt(args, "threadId") orelse 0;
            const Src = struct { name: []const u8, path: []const u8, sourceReference: i64 = 0 };
            const F = struct { id: i64, name: []const u8, source: ?Src, line: u64, column: u64, instructionPointerReference: []const u8, moduleId: i64 = 1 };
            const src: Src = .{ .name = std.Io.Dir.path.basename(self.file), .path = self.file };
            const frames = [_]F{
                .{ .id = 1000 + thread * 10, .name = if (thread == 1) "main" else "work", .source = src, .line = self.line, .column = 1, .instructionPointerReference = "0x140001010" },
                .{ .id = 1001 + thread * 10, .name = "start", .source = if (self.words == .lldb) .{ .name = "start", .path = "k.dll`start", .sourceReference = 1 } else null, .line = 0, .column = 0, .instructionPointerReference = "0x140000500" },
            };
            try self.respond(r.seq, cmd, .{ .stackFrames = &frames, .totalFrames = frames.len });
        } else if (eq(cmd, "scopes")) {
            const S = struct { name: []const u8, presentationHint: []const u8, variablesReference: i64, expensive: bool };
            try self.respond(r.seq, cmd, .{ .scopes = &[_]S{
                .{ .name = "Locals", .presentationHint = "locals", .variablesReference = 10, .expensive = false },
                .{ .name = "Registers", .presentationHint = "registers", .variablesReference = 20, .expensive = false },
                .{ .name = "Globals", .presentationHint = "globals", .variablesReference = 30, .expensive = true },
            } });
        } else if (eq(cmd, "variables")) {
            const V = struct { name: []const u8, value: []const u8, type: []const u8, variablesReference: i64, evaluateName: ?[]const u8 = null };
            const x = try arena.print("{d}", .{self.x});
            const ref = types.optInt(args, "variablesReference") orelse 0;
            const vars: []const V = switch (ref) {
                10 => &.{ .{ .name = "x", .value = x, .type = "int", .variablesReference = 0, .evaluateName = "x" }, .{ .name = "p", .value = "{x=1, y=2}", .type = "struct point", .variablesReference = 11 } },
                11 => &.{ .{ .name = "x", .value = "1", .type = "int", .variablesReference = 0 }, .{ .name = "y", .value = "2", .type = "int", .variablesReference = 0 } },
                20 => &.{.{ .name = "rip", .value = "0x140001010", .type = "unsigned long long", .variablesReference = 0 }},
                else => &.{},
            };
            try self.respond(r.seq, cmd, .{ .variables = vars });
        } else if (eq(cmd, "evaluate")) {
            const expr = types.optString(args, "expression") orelse "";
            if (eq(expr, "x")) {
                try self.respond(r.seq, cmd, .{ .result = try arena.print("{d}", .{self.x}), .type = "int", .variablesReference = 0 });
            } else if (eq(expr, "x + 1")) {
                try self.respond(r.seq, cmd, .{ .result = try arena.print("{d}", .{self.x + 1}), .type = "int", .variablesReference = 0 });
            } else if (eq(expr, "&(x)")) {
                try self.respond(r.seq, cmd, .{ .result = "0x140001018", .type = "int *", .variablesReference = 0 });
            } else if (eq(expr, "&p")) {
                try self.respond(r.seq, cmd, .{ .result = "0x140001020 <p>", .type = "struct point *", .variablesReference = 0 });
            } else if (eq(expr, "p")) {
                try self.respond(r.seq, cmd, .{ .result = "{x=1, y=2}", .type = "struct point", .variablesReference = 11, .memoryReference = "0x140001020" });
            } else try self.fail(r.seq, cmd, "Cannot evaluate this.");
        } else if (eq(cmd, "stepInTargets")) {
            const T = struct { id: i64, label: []const u8 };
            const got: []const T = switch (self.line) {
                10 => &.{ .{ .id = 70, .label = "g(int)" }, .{ .id = 71, .label = "h(int)" } },
                71 => &.{.{ .id = 90, .label = "k(int)" }},
                else => &.{},
            };
            try self.respond(r.seq, cmd, .{ .targets = got });
        } else if (eq(cmd, "stepIn") and types.optInt(args, "targetId") != null) {
            try self.respond(r.seq, cmd, null);
            self.line = @intCast(types.optInt(args, "targetId") orelse 0);
            try self.stop("step");
        } else if (eq(cmd, "next") or eq(cmd, "stepIn") or eq(cmd, "stepOut")) {
            try self.respond(r.seq, cmd, null);
            self.line += 1;
            try self.stop("step");
        } else if (eq(cmd, "continue")) {
            try self.respond(r.seq, cmd, .{ .allThreadsContinued = true });
            try self.goOn(self.line + 1);
        } else if (eq(cmd, "pause")) {
            try self.respond(r.seq, cmd, null);
            self.paused = true;
            switch (self.words) {
                .protocol => try self.stop("pause"),
                .gdb => try self.stop("stopped"),
                .lldb => try self.event("stopped", .{ .reason = "exception", .description = "Exception 0x80000003 encountered at address 0x7ff800001000", .threadId = 3, .allThreadsStopped = true }),
            }
        } else if (self.stuck and (eq(cmd, "terminate") or eq(cmd, "disconnect"))) {} else if (eq(cmd, "terminate")) {
            try self.respond(r.seq, cmd, null);
            try self.event("terminated", null);
        } else if (eq(cmd, "disconnect")) {
            const kills = if (types.get(args, "terminateDebuggee")) |b| b == .bool and b.bool else false;
            if (self.attached or !kills) try self.event("output", .{ .category = "stdout", .output = if (kills) "ended" else "let go" });
            try self.respond(r.seq, cmd, null);
            return false;
        } else try self.fail(r.seq, cmd, "Not supported.");
        return true;
    }
};

fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
    const io = init.io;
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    // the last byte of STATUS_DLL_NOT_FOUND
    if (argv.len > 1 and eq(argv[1], "--no-dll")) return 0x35;
    var fake: Fake = .{ .gpa = gpa, .io = io, .out = Io.File.stdout() };
    if (init.environ_map.get("LLDB_USE_LLDB_SERVER")) |v| fake.variable = v;
    defer {
        gpa.free(fake.program);
        gpa.free(fake.file);
        fake.bps.deinit(gpa);
    }
    var reader: dap.base.Reader = .{};
    defer reader.deinit(gpa);
    var buf: [4096]u8 = undefined;
    const in = Io.File.stdin();
    while (true) {
        const n = in.readStreaming(io, &.{&buf}) catch return 1;
        if (n == 0) return 1;
        try reader.feed(gpa, buf[0..n]);
        while (try reader.next()) |body| {
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            if (!try fake.handle(arena.allocator(), body)) return 0;
        }
    }
}
