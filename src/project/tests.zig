//! What a run of the build's test step says of its tests (#287), read from
//! the output of `zig build test --summary all`: the summary, each test
//! run's counts and time from the tree of steps, and each test that failed,
//! leaked or timed out, with its message and the first place in the
//! project's files it names.

const std = @import("std");
const CompileCommands = @import("CompileCommands.zig");
const locations = @import("locations.zig");

const Allocator = std.mem.Allocator;
const Location = locations.Location;

/// A test run's line in the tree: `run test NAME 3 pass, 1 fail (4 total) 2s`.
pub const Step = struct {
    name: []const u8,
    /// What the line says after the name.
    status: []const u8,
    pass: u32 = 0,
    skip: u32 = 0,
    fail: u32 = 0,
    crash: u32 = 0,
    timeout: u32 = 0,
    leaks: u32 = 0,
    total: u32 = 0,
    /// As the build writes it, `2s`; empty for none.
    time: []const u8 = "",

    pub fn failed(self: Step) bool {
        return self.fail + self.crash + self.timeout + self.leaks != 0 or std.mem.find(u8, self.status, "fail") != null or std.mem.find(u8, self.status, "error") != null;
    }
};

pub const Failure = struct {
    pub const Kind = enum { failed, leaked, timed_out };

    /// The test's full name, `module.test.name`.
    name: []const u8,
    kind: Kind,
    /// The message's lines, without the indentation the build gives them.
    text: []const u8,
    place: ?Location,

    /// The name the test was given, after its module's.
    pub fn shortName(self: Failure) []const u8 {
        const i = std.mem.find(u8, self.name, ".test.") orelse return self.name;
        return self.name[i + ".test.".len ..];
    }
};

pub const Results = struct {
    /// The `Build Summary` line; empty when the run wrote none.
    summary: []const u8 = "",
    steps: []const Step = &.{},
    failures: []const Failure = &.{},
};

/// The results in `output`, in `arena`; `root` is the project's folder,
/// whose places are preferred.
pub fn parse(arena: Allocator, output: []const u8, root: []const u8) Allocator.Error!Results {
    var steps: std.ArrayList(Step) = .empty;
    var failures: std.ArrayList(Failure) = .empty;
    var summary: []const u8 = "";
    var lines = std.mem.splitScalar(u8, output, '\n');
    var pending = lines.next();
    while (pending) |raw| {
        pending = lines.next();
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (std.mem.startsWith(u8, line, "Build Summary: ")) summary = line["Build Summary: ".len..];
        if (std.mem.find(u8, line, "run test ")) |i| if (std.mem.find(u8, line[0..i], "+- ") != null) {
            const s = step(line[i + "run test ".len ..]);
            // the tree repeats a failed step's line: the last one stands
            for (steps.items) |*old| {
                if (!std.mem.eql(u8, old.name, s.name)) continue;
                old.* = s;
                break;
            } else try steps.append(arena, s);
            continue;
        };
        const f = failureHead(line) orelse continue;
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(arena, f.rest);
        // its message: the lines indented below it
        while (pending) |next| : (pending = lines.next()) {
            if (next.len == 0 or (next[0] != ' ' and next[0] != '\t')) break;
            if (text.items.len != 0) try text.append(arena, '\n');
            // indented as `error: ` is long; the code's own indentation kept
            const indent = "       ";
            const body = if (std.mem.startsWith(u8, next, indent)) next[indent.len..] else std.mem.trimStart(u8, next, " \t");
            try text.appendSlice(arena, std.mem.trimEnd(u8, body, "\r"));
        }
        try failures.append(arena, .{ .name = f.name, .kind = f.kind, .text = text.items, .place = try placeIn(arena, text.items, root) });
    }
    return .{ .summary = summary, .steps = steps.items, .failures = failures.items };
}

/// The step of a line's part after `run test `.
fn step(rest: []const u8) Step {
    const end = std.mem.findScalar(u8, rest, ' ') orelse rest.len;
    var s: Step = .{ .name = rest[0..end], .status = std.mem.trim(u8, rest[end..], " ") };
    var words = std.mem.tokenizeAny(u8, s.status, " ,;()");
    var number: ?u32 = null;
    while (words.next()) |w| {
        if (std.fmt.parseInt(u32, w, 10)) |n| {
            number = n;
            continue;
        } else |_| {}
        if (number) |n| {
            const names = [_][]const u8{ "pass", "skip", "fail", "crash", "timeout", "leaks", "total" };
            const fields = [_]*u32{ &s.pass, &s.skip, &s.fail, &s.crash, &s.timeout, &s.leaks, &s.total };
            for (names, fields) |name, field| if (std.mem.eql(u8, w, name)) {
                field.* = n;
            };
        } else if (s.time.len == 0 and isTime(w)) s.time = w;
        number = null;
    }
    return s;
}

/// Whether `w` is a time as the build writes one: digits and a unit.
fn isTime(w: []const u8) bool {
    const digits = std.mem.findNone(u8, w, "0123456789") orelse return false;
    if (digits == 0) return false;
    const unit = w[digits..];
    for ([_][]const u8{ "ns", "us", "ms", "s", "m" }) |u| if (std.mem.eql(u8, unit, u)) return true;
    return false;
}

const Head = struct { name: []const u8, kind: Failure.Kind, rest: []const u8 };

/// A line that begins a test's failure: `error: 'NAME' failed:`, `leaked`
/// or `timed out`.
fn failureHead(line: []const u8) ?Head {
    const prefix = "error: '";
    if (!std.mem.startsWith(u8, line, prefix)) return null;
    const body = line[prefix.len..];
    const marks = [_][]const u8{ "' failed", "' leaked", "' timed out" };
    const kinds = [_]Failure.Kind{ .failed, .leaked, .timed_out };
    for (marks, kinds) |m, k| if (std.mem.findLast(u8, body, m)) |i| {
        const rest = std.mem.trim(u8, body[i + m.len ..], " :");
        return .{ .name = body[0..i], .kind = k, .rest = rest };
    };
    return null;
}

/// The first place in `text` in a file under `root`, or the first place.
fn placeIn(arena: Allocator, text: []const u8, root: []const u8) Allocator.Error!?Location {
    var first: ?Location = null;
    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |line| for (try locations.find(arena, line)) |l| {
        if (under(root, l.path)) return l;
        if (first == null) first = l;
    };
    return first;
}

/// Whether `path` is in the folder `root`, as Windows compares paths.
fn under(root: []const u8, path: []const u8) bool {
    if (root.len == 0 or path.len <= root.len) return false;
    if (!CompileCommands.samePath(root, path[0..root.len])) return false;
    return path[root.len] == '\\' or path[root.len] == '/';
}
