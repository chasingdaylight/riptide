//! The text of the Output view: what the project's build writes, as it
//! comes, after a line with its command line and before one that says how
//! it ended. A buffer, as the RAD Debugger keeps its output in a text
//! buffer it shows in a code view.

const std = @import("std");
const text = @import("rstd").text;
const project_mod = @import("../project/__root__.zig");

const Allocator = std.mem.Allocator;
const Build = project_mod.Build;

pub const Output = struct {
    buf: text.Buffer,
    /// The build's run shown, by its count.
    runs: u64 = 0,
    /// How much of the build's output the buffer holds.
    shown: usize = 0,
    /// Whether the line that says how the run ended is written.
    ended: bool = true,

    pub fn init(gpa: Allocator) Allocator.Error!Output {
        return .{ .buf = try .init(gpa) };
    }

    pub fn deinit(self: *Output) void {
        self.buf.deinit();
    }

    /// Empties the text, which then goes on from where `build` is.
    pub fn clear(self: *Output, build: *const Build) Allocator.Error!void {
        const gpa = self.buf.gpa;
        const fresh: text.Buffer = try .init(gpa);
        self.buf.deinit();
        self.buf = fresh;
        self.runs = build.runs;
        self.shown = build.output.items.len;
        self.ended = !build.running();
    }

    /// Brings the text up to `build`: begins again for a new run, with its
    /// command line, adds what came, and at the end a line that says how
    /// it ended. True when the text changed.
    pub fn sync(self: *Output, gpa: Allocator, build: *const Build) Allocator.Error!bool {
        var changed = false;
        if (build.runs != self.runs) {
            try self.clear(build);
            self.shown = 0;
            self.ended = false;
            if (build.argv.len != 0) {
                var arena: std.heap.ArenaAllocator = .init(gpa);
                defer arena.deinit();
                // quoted, so that it can be run again in a terminal
                try self.append(try project_mod.CompileCommands.join(arena.allocator(), build.argv));
                try self.append("\n");
            }
            changed = true;
        }
        const out = build.output.items;
        if (self.shown < out.len) {
            try self.append(out[self.shown..]);
            self.shown = out.len;
            changed = true;
        }
        if (!self.ended) if (build.end) |e| {
            const found = build.problemsFound();
            var errors: usize = 0;
            var warnings: usize = 0;
            for (found) |p| switch (p.severity) {
                .@"error" => errors += 1,
                .warning => warnings += 1,
                .note => {},
            };
            const how = try endLine(gpa, e, build.argv);
            defer gpa.free(how);
            const counts = try gpa.print("{s}{s} (errors: {d}, warnings: {d}).\n", .{ if (out.len != 0 and out[out.len - 1] != '\n') "\n" else "", how, errors, warnings });
            defer gpa.free(counts);
            try self.append(counts);
            self.ended = true;
            changed = true;
        };
        return changed;
    }

    /// Adds `lines` after what the text holds, on a line of their own: what
    /// a command shows in the Output view besides the build's.
    pub fn note(self: *Output, lines: []const u8) Allocator.Error!void {
        const n = self.buf.len();
        if (n != 0 and self.buf.byteAt(n - 1) != '\n') try self.append("\n");
        try self.append(lines);
    }

    /// Adds `bytes` as they come: what a debugged program writes (#329).
    pub fn write(self: *Output, bytes: []const u8) Allocator.Error!void {
        try self.append(bytes);
    }

    fn append(self: *Output, bytes: []const u8) Allocator.Error!void {
        const end = self.buf.len();
        self.buf.replace(.{ .min = end, .max = end }, bytes) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.RangeOutsideText, error.RangesOverlap => std.debug.panic("an append to the output was out of order: {t}", .{err}),
        };
    }
};

/// What the end of a run says of it, in `gpa`.
pub fn endLine(gpa: Allocator, end: project_mod.Process.End, argv: []const []const u8) Allocator.Error![]u8 {
    return switch (end) {
        .exited => |code| if (code == 0) gpa.dupe(u8, "Succeeded") else gpa.print("Failed with exit code {d}", .{code}),
        .killed => gpa.dupe(u8, "Ended without an exit code"),
        .stopped => gpa.dupe(u8, "Stopped"),
        .failed => |why| gpa.print("{s} could not be started ({s}); set \"zig\" in {s}", .{ if (argv.len != 0) argv[0] else "zig", why, project_mod.Settings.file_name }),
    };
}
