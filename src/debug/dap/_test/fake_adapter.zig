//! A debug adapter for the tests, built by `zig build test`: it debugs no
//! program, but answers as an adapter would of one whose `main` is at line
//! 10 of the launched program's `main.c`, or of the file of the first
//! breakpoint. After `configurationDone` the program stops at its entry
//! where asked, else at the first breakpoint, else it writes a line and
//! exits with code 3, as it does when continued. It has two threads; a frame
//! of `main` and one of `start`; scopes of locals (`x` = 3, and `p`, a
//! struct of two), registers (`rip`) and globals, said to be expensive; it
//! evaluates `x` and `x + 1`. A step goes a line on. A program named
//! `missing.exe` cannot be launched, and with the argument `--crash` the
//! adapter ends as it is launched; with `--stuck` it does not answer
//! `terminate` and `disconnect`. It writes `launch`'s
//! `greeting`, says an event no client knows when it starts, and a module.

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
    program: []u8 = &.{},
    file: []u8 = &.{},
    line: u64 = 10,
    stop_on_entry: bool = false,
    /// The line of the first breakpoint, and its ID; 0 for none.
    bp_line: u64 = 0,
    bp_id: i64 = 0,
    next_bp: i64 = 100,
    stuck: bool = false,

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
        const hits: []const i64 = if (std.mem.eql(u8, reason, "breakpoint")) &.{self.bp_id} else &.{};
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
            try self.respond(r.seq, cmd, .{ .supportsConfigurationDoneRequest = true, .supportsFunctionBreakpoints = true, .supportsTerminateRequest = true });
            try self.event("progressStart", .{ .progressId = "p", .title = "Loading" });
            try self.event("initialized", null);
        } else if (eq(cmd, "launch")) {
            const program = types.optString(args, "program") orelse "";
            if (eq(std.Io.Dir.path.basename(program), "missing.exe")) {
                try self.fail(r.seq, cmd, "There is no such program.");
                return true;
            }
            for (try types.list(args, "args")) |a| if (a == .string and eq(a.string, "--crash")) return false;
            for (try types.list(args, "args")) |a| if (a == .string and eq(a.string, "--stuck")) {
                self.stuck = true;
            };
            self.program = try self.gpa.dupe(u8, program);
            const dir = std.Io.Dir.path.dirname(program) orelse ".";
            if (self.file.len == 0) self.file = try std.Io.Dir.path.join(self.gpa, &.{ dir, "main.c" });
            self.stop_on_entry = if (types.get(args, "stopOnEntry")) |b| b == .bool and b.bool else false;
            // an argument of its own, from the target's setting
            if (types.optString(args, "greeting")) |g| try self.event("output", .{ .category = "stdout", .output = g });
            try self.respond(r.seq, cmd, null);
            try self.event("module", .{ .reason = "new", .module = .{ .id = 1, .name = std.Io.Dir.path.basename(program), .path = program, .symbolStatus = "Symbols loaded." } });
        } else if (eq(cmd, "setBreakpoints")) {
            const path = types.optString(types.get(args, "source"), "path") orelse "";
            const list = try types.list(args, "breakpoints");
            const Bp = struct { id: i64, verified: bool, line: u64 };
            const out = try arena.alloc(Bp, list.len);
            for (list, out) |b, *o| {
                o.* = .{ .id = self.next_bp, .verified = true, .line = @intCast(types.optInt(b, "line") orelse 0) };
                self.next_bp += 1;
            }
            if (out.len != 0 and self.bp_line == 0) {
                self.bp_line = out[0].line;
                self.bp_id = out[0].id;
                self.gpa.free(self.file);
                self.file = try self.gpa.dupe(u8, path);
            }
            try self.respond(r.seq, cmd, .{ .breakpoints = out });
        } else if (eq(cmd, "setFunctionBreakpoints")) {
            try self.respond(r.seq, cmd, .{ .breakpoints = &[_]struct { verified: bool }{} });
        } else if (eq(cmd, "configurationDone")) {
            try self.respond(r.seq, cmd, null);
            if (self.stop_on_entry) {
                try self.stop("entry");
            } else if (self.bp_line != 0) {
                self.line = self.bp_line;
                try self.stop("breakpoint");
            } else try self.exit();
        } else if (eq(cmd, "threads")) {
            const T = struct { id: i64, name: []const u8 };
            try self.respond(r.seq, cmd, .{ .threads = &[_]T{ .{ .id = 1, .name = "main" }, .{ .id = 2, .name = "worker" } } });
        } else if (eq(cmd, "stackTrace")) {
            const thread = types.optInt(args, "threadId") orelse 0;
            const Src = struct { name: []const u8, path: []const u8 };
            const F = struct { id: i64, name: []const u8, source: ?Src, line: u64, column: u64, instructionPointerReference: []const u8 };
            const src: Src = .{ .name = std.Io.Dir.path.basename(self.file), .path = self.file };
            const frames = [_]F{
                .{ .id = 1000 + thread * 10, .name = if (thread == 1) "main" else "work", .source = src, .line = self.line, .column = 1, .instructionPointerReference = "0x140001010" },
                .{ .id = 1001 + thread * 10, .name = "start", .source = null, .line = 0, .column = 0, .instructionPointerReference = "0x140000500" },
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
            const V = struct { name: []const u8, value: []const u8, type: []const u8, variablesReference: i64 };
            const ref = types.optInt(args, "variablesReference") orelse 0;
            const vars: []const V = switch (ref) {
                10 => &.{ .{ .name = "x", .value = "3", .type = "int", .variablesReference = 0 }, .{ .name = "p", .value = "{x=1, y=2}", .type = "struct point", .variablesReference = 11 } },
                11 => &.{ .{ .name = "x", .value = "1", .type = "int", .variablesReference = 0 }, .{ .name = "y", .value = "2", .type = "int", .variablesReference = 0 } },
                20 => &.{.{ .name = "rip", .value = "0x140001010", .type = "unsigned long long", .variablesReference = 0 }},
                else => &.{},
            };
            try self.respond(r.seq, cmd, .{ .variables = vars });
        } else if (eq(cmd, "evaluate")) {
            const expr = types.optString(args, "expression") orelse "";
            if (eq(expr, "x")) {
                try self.respond(r.seq, cmd, .{ .result = "3", .type = "int", .variablesReference = 0 });
            } else if (eq(expr, "x + 1")) {
                try self.respond(r.seq, cmd, .{ .result = "4", .type = "int", .variablesReference = 0 });
            } else try self.fail(r.seq, cmd, "Cannot evaluate this.");
        } else if (eq(cmd, "next") or eq(cmd, "stepIn") or eq(cmd, "stepOut")) {
            try self.respond(r.seq, cmd, null);
            self.line += 1;
            try self.stop("step");
        } else if (eq(cmd, "continue")) {
            try self.respond(r.seq, cmd, .{ .allThreadsContinued = true });
            try self.exit();
        } else if (eq(cmd, "pause")) {
            try self.respond(r.seq, cmd, null);
            try self.stop("pause");
        } else if (self.stuck and (eq(cmd, "terminate") or eq(cmd, "disconnect"))) {} else if (eq(cmd, "terminate")) {
            try self.respond(r.seq, cmd, null);
            try self.event("terminated", null);
        } else if (eq(cmd, "disconnect")) {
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
    var fake: Fake = .{ .gpa = gpa, .io = io, .out = Io.File.stdout() };
    defer {
        gpa.free(fake.program);
        gpa.free(fake.file);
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
