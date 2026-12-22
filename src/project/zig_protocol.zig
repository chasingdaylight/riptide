//! The messages of Zig's own protocols, as bytes (#336): the test runner's,
//! which a test binary speaks with `--listen=-`, and the build runner's,
//! which `zig build --listen=-` speaks, both framed as `std.zig.Server` and
//! `std.zig.Client` frame them. Read from what a process wrote and written
//! for what it reads; plain data, without the process.

const std = @import("std");

const Allocator = std.mem.Allocator;
const Reader = std.Io.Reader;
const InMessage = std.zig.Server.Message;
const OutMessage = std.zig.Client.Message;

pub const Tag = InMessage.Tag;

/// The build runner's protocol version this reads (`std.zig.Server.build_system_version`).
pub const build_system_version = std.zig.Server.build_system_version;

pub const Error = error{Malformed};

pub const Message = struct {
    tag: Tag,
    body: []const u8,
};

pub const Next = struct {
    message: Message,
    /// The bytes it takes, its header's with its body's.
    len: usize,
};

/// The message at the start of `bytes`; null until all of it has come.
pub fn next(bytes: []const u8) ?Next {
    const header_len = @sizeOf(InMessage.Header);
    if (bytes.len < header_len) return null;
    const tag = std.mem.readInt(u32, bytes[0..4], .little);
    const body_len = std.mem.readInt(u32, bytes[4..8], .little);
    if (bytes.len - header_len < body_len) return null;
    return .{
        .message = .{ .tag = @fromBackingInt(tag), .body = bytes[header_len..][0..body_len] },
        .len = header_len + body_len,
    };
}

/// Appends a message to `out`.
pub fn write(gpa: Allocator, out: *std.ArrayList(u8), tag: OutMessage.Tag, body: []const u8) Allocator.Error!void {
    var header: [8]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], @backingInt(tag), .little);
    std.mem.writeInt(u32, header[4..8], @intCast(body.len), .little);
    try out.appendSlice(gpa, &header);
    try out.appendSlice(gpa, body);
}

/// Appends a request to run test `index`.
pub fn writeRunTest(gpa: Allocator, out: *std.ArrayList(u8), index: u32) Allocator.Error!void {
    var body: [4]u8 = undefined;
    std.mem.writeInt(u32, &body, index, .little);
    try write(gpa, out, .run_test, &body);
}

/// Appends a request to make `steps`, the configuration's step indices.
pub fn writeBuildSteps(gpa: Allocator, out: *std.ArrayList(u8), steps: []const u32) Allocator.Error!void {
    var header: std.ArrayList(u8) = .empty;
    defer header.deinit(gpa);
    try header.ensureTotalCapacity(gpa, 8 + 4 * steps.len);
    var word: [4]u8 = undefined;
    std.mem.writeInt(u32, &word, @intCast(steps.len), .little);
    header.appendSliceAssumeCapacity(&word);
    // the flags: no watching
    std.mem.writeInt(u32, &word, 0, .little);
    header.appendSliceAssumeCapacity(&word);
    for (steps) |s| {
        std.mem.writeInt(u32, &word, s, .little);
        header.appendSliceAssumeCapacity(&word);
    }
    try write(gpa, out, .bsp_build_steps, header.items);
}

/// The names of a test binary's tests, from its `test_metadata`, in `arena`.
pub fn testNames(arena: Allocator, body: []const u8) (Error || Allocator.Error)![]const []const u8 {
    var r: Reader = .fixed(body);
    const hdr = r.takeStruct(InMessage.TestMetadata, .little) catch return error.Malformed;
    const names = r.take(@as(usize, hdr.tests_len) * 4) catch return error.Malformed;
    // the messages expected of panics
    _ = r.take(@as(usize, hdr.tests_len) * 4) catch return error.Malformed;
    const strings = r.take(hdr.string_bytes_len) catch return error.Malformed;
    const out = try arena.alloc([]const u8, hdr.tests_len);
    for (out, 0..) |*o, i| {
        const at = std.mem.readInt(u32, names[i * 4 ..][0..4], .little);
        if (at >= strings.len) return error.Malformed;
        o.* = try arena.dupe(u8, std.mem.sliceTo(strings[at..], 0));
    }
    return out;
}

pub const Status = InMessage.TestResults.Status;

pub const Result = struct {
    index: u32,
    status: Status,
    leaks: u32,
    log_errors: u32,
};

/// What a `test_results` says of a test.
pub fn testResult(body: []const u8) Error!Result {
    var r: Reader = .fixed(body);
    const tr = r.takeStruct(InMessage.TestResults, .little) catch return error.Malformed;
    return .{ .index = tr.index, .status = tr.flags.status, .leaks = tr.flags.leak_count, .log_errors = tr.flags.log_err_count };
}

/// The protocol version a build's `bsp_handshake` gives.
pub fn handshakeVersion(body: []const u8) Error!u32 {
    if (body.len < 4) return error.Malformed;
    return std.mem.readInt(u32, body[0..4], .little);
}

pub const PathPrefix = InMessage.PathPrefix;

pub const GeneratedFile = struct {
    index: u32,
    prefix: PathPrefix,
    sub_path: []const u8,
};

pub const StepStatus = InMessage.BuildStepCompleted.Status;

pub const StepCompleted = struct {
    step: u32,
    status: StepStatus,
    /// Its errors as the build writes them; empty for none.
    errors: []const u8,
    files: []const GeneratedFile,
};

/// What a `bsp_step_completed` says, in `arena`.
pub fn stepCompleted(arena: Allocator, body: []const u8) (Error || Allocator.Error)!StepCompleted {
    var r: Reader = .fixed(body);
    const sc = r.takeStruct(InMessage.BuildStepCompleted, .little) catch return error.Malformed;
    const bundle = std.zig.ErrorBundle.readAlloc(&r, arena, sc.error_bundle.extra_len, sc.error_bundle.string_bytes_len) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.Malformed,
    };
    var text: std.Io.Writer.Allocating = .init(arena);
    bundle.renderToWriter(.{}, &text.writer) catch return error.OutOfMemory;
    const heads = try arena.alloc(InMessage.GeneratedFile, sc.generated_files_len);
    for (heads) |*h| h.* = r.takeStruct(InMessage.GeneratedFile, .little) catch return error.Malformed;
    const files = try arena.alloc(GeneratedFile, heads.len);
    for (heads, files) |h, *f| {
        const prefix = r.takeByte() catch return error.Malformed;
        if (prefix >= @typeInfo(PathPrefix).@"enum".field_names.len) return error.Malformed;
        const sub = r.take(h.path_len) catch return error.Malformed;
        f.* = .{ .index = @backingInt(h.index), .prefix = @fromBackingInt(prefix), .sub_path = try arena.dupe(u8, sub) };
    }
    return .{ .step = @backingInt(sc.step_index), .status = sc.status, .errors = text.written(), .files = files };
}
