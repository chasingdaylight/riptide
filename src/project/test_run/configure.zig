//! The first part of a run of the tests (#336): `zig build --listen=-` gives
//! the build's configuration, the test binaries of the step are found in
//! it (`test_plan.zig`), and the build is asked to make them alone.

const std = @import("std");
const test_plan = @import("../test_plan.zig");
const test_launch = @import("../test_launch.zig");
const picks = @import("picks.zig");
const zig_protocol = @import("../zig_protocol.zig");
const Channel = @import("Channel.zig");
const TestRun = @import("../TestRun.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const Built = enum { built, unsupported };

/// Builds the step's test binaries by the build's protocol; null when the
/// build could not be configured or started, which the log says.
pub fn build(run: *TestRun, argv: []const []const u8) Allocator.Error!?Built {
    const process = run.startProcess(argv, .{}) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            try run.note("No thread could be started for the build\n", .{});
            return null;
        },
    };
    var ch: Channel = .{ .process = process };
    defer ch.deinit(run.gpa);
    defer noteErrors(run, &ch) catch {};
    var plan: []const test_plan.Binary = &.{};
    var waiting: usize = 0;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(run.gpa);
    while (try ch.next(run)) |m| {
        const a = run.arena.allocator();
        switch (m.tag) {
            .bsp_handshake => {
                const v = zig_protocol.handshakeVersion(m.body) catch return .unsupported;
                if (v != zig_protocol.build_system_version) return .unsupported;
            },
            .bsp_configuration_failed => {
                try noteBundle(run, m.body);
                return null;
            },
            .bsp_configuration => {
                plan = readPlan(run, m.body) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.NoSuchStep => {
                        try run.note("The build has no step named {s}\n", .{run.options.step});
                        return null;
                    },
                    error.Unreadable => return .unsupported,
                };
                try addBinaries(run, plan);
                var steps: std.ArrayList(u32) = .empty;
                // only the binaries that have a test to run are built
                for (plan) |b| {
                    if (!picks.binary(run, b.name)) continue;
                    if (std.mem.findScalar(u32, steps.items, b.compile_step) == null) try steps.append(a, b.compile_step);
                    // and the DLLs they link, for their paths
                    for (b.dlls) |d| if (std.mem.findScalar(u32, steps.items, d.compile_step) == null) try steps.append(a, d.compile_step);
                }
                waiting = steps.items.len;
                out.clearRetainingCapacity();
                if (waiting == 0) {
                    try zig_protocol.write(run.gpa, &out, .exit, "");
                    try ch.send(out.items);
                    return .built;
                }
                try zig_protocol.writeBuildSteps(run.gpa, &out, steps.items);
                try ch.send(out.items);
            },
            .bsp_step_completed => {
                const sc = zig_protocol.stepCompleted(a, m.body) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.Malformed => return .unsupported,
                };
                if (sc.errors.len != 0) try run.note("{s}", .{sc.errors});
                try stepDone(run, plan, sc);
            },
            .bsp_build_completed => {
                out.clearRetainingCapacity();
                try zig_protocol.write(run.gpa, &out, .exit, "");
                try ch.send(out.items);
                // what was not said built was not
                run.mutex.lockUncancelable(run.io);
                for (run.binaries.items) |*b| if (b.state == .building) {
                    b.state = .not_built;
                };
                run.changes += 1;
                run.mutex.unlock(run.io);
                run.callWake();
                return .built;
            },
            else => {},
        }
    }
    if (run.stopping()) return null;
    if (plan.len == 0) {
        try run.note("The build ended before it gave its configuration\n", .{});
        return null;
    }
    return .built;
}

/// Puts what the process wrote to standard error in the log.
fn noteErrors(run: *TestRun, ch: *Channel) Allocator.Error!void {
    try ch.process.takeErrors(run.gpa, &ch.errors);
    if (ch.errors.items.len == 0) return;
    try run.note("{s}", .{ch.errors.items});
    if (ch.errors.items[ch.errors.items.len - 1] != '\n') try run.note("\n", .{});
    ch.errors.clearRetainingCapacity();
}

/// Writes an error bundle's messages to the log.
fn noteBundle(run: *TestRun, body: []const u8) Allocator.Error!void {
    var arena: std.heap.ArenaAllocator = .init(run.gpa);
    defer arena.deinit();
    const eb = std.zig.Server.allocErrorBundle(arena.allocator(), body) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.EndOfStream => return,
    };
    var text: Io.Writer.Allocating = .init(arena.allocator());
    eb.renderToWriter(.{}, &text.writer) catch return error.OutOfMemory;
    try run.note("{s}", .{text.written()});
}

const PlanError = error{ NoSuchStep, Unreadable } || Allocator.Error;

/// The test binaries of the step, from the configuration file `body` names.
fn readPlan(run: *TestRun, body: []const u8) PlanError![]const test_plan.Binary {
    const a = run.arena.allocator();
    const path = try Io.Dir.path.resolveAlloc(a, &.{ run.options.root, body });
    const file = Io.Dir.cwd().openFile(run.io, path, .{}) catch return error.Unreadable;
    defer file.close(run.io);
    const conf = std.Build.Configuration.loadFile(a, run.io, file) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.Unreadable,
    };
    return test_plan.find(a, &conf, run.options.step, run.options.root);
}

fn addBinaries(run: *TestRun, plan: []const test_plan.Binary) Allocator.Error!void {
    run.plan = plan;
    run.mutex.lockUncancelable(run.io);
    defer run.mutex.unlock(run.io);
    for (plan, 0..) |b, i| {
        if (picks.binary(run, b.name)) {
            try run.binaries.append(run.gpa, .{ .name = b.name });
            continue;
        }
        // a binary with no test to run is left as the run before left it
        var kept = picks.previousBinary(run, b.name);
        kept.name = b.name;
        if (kept.state == .building or kept.state == .built or kept.state == .running) kept.state = .ran;
        try run.binaries.append(run.gpa, kept);
        try picks.keepAll(run, @intCast(i), b.name);
    }
    run.changes += 1;
}

/// Takes a compile step's end: the binaries it makes are built, at the
/// path its generated file gives, or not; a DLL's path is kept.
fn stepDone(run: *TestRun, plan: []const test_plan.Binary, sc: zig_protocol.StepCompleted) Allocator.Error!void {
    const a = run.arena.allocator();
    run.mutex.lockUncancelable(run.io);
    defer run.mutex.unlock(run.io);
    if (sc.status == .success) for (plan) |p| for (p.dlls) |d| {
        if (d.compile_step != sc.step) continue;
        for (sc.files) |f| if (f.index == d.bin) if (try pathOf(run, a, f)) |path| try run.dll_paths.put(a, d.bin, path);
    };
    for (plan, run.binaries.items) |p, *b| {
        if (p.compile_step != sc.step or !picks.binary(run, p.name)) continue;
        b.state = .not_built;
        if (sc.status != .success) continue;
        for (sc.files) |f| if (f.index == p.bin) {
            b.path = (try pathOf(run, a, f)) orelse continue;
            b.state = .built;
        };
    }
    run.changes += 1;
}

/// Where a generated file is, from its prefix: the project's folder and
/// the cache in it, which the run names; null for another.
fn pathOf(run: *TestRun, a: Allocator, f: zig_protocol.GeneratedFile) Allocator.Error!?[]const u8 {
    const base: []const u8 = switch (f.prefix) {
        .cwd, .build_root => run.options.root,
        .local_cache => try Io.Dir.path.join(a, &.{ run.options.root, test_launch.cache_dir }),
        .global_cache, .zig_lib => return null,
    };
    return try Io.Dir.path.resolveAlloc(a, &.{ base, f.sub_path });
}
