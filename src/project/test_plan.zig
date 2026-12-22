//! Which test binaries a step of the build runs (#336), read from the
//! build's configuration (`std.Build.Configuration`, which `zig build
//! --listen=-` names): each run of a test binary through the test runner's
//! protocol among the step's dependencies, the step that compiles it and
//! the generated file that is the binary, how the run starts it
//! (`test_launch.zig`) and the DLLs it links (`test_dlls.zig`).

const std = @import("std");
const test_launch = @import("test_launch.zig");
const test_dlls = @import("test_dlls.zig");

const Allocator = std.mem.Allocator;
const Configuration = std.Build.Configuration;

pub const Binary = struct {
    /// Its name in the build, `test`, then its root source file when it has
    /// one.
    name: []const u8,
    run_step: u32,
    compile_step: u32,
    /// The generated file that is the binary.
    bin: u32,
    launch: test_launch.Launch,
    /// The DLLs of the build it links, whose folders go on its `PATH`.
    dlls: []const test_dlls.Dll = &.{},
};

pub const Error = error{NoSuchStep} || Allocator.Error;

/// The binaries the top-level step `top` runs as tests, in `arena`, in the
/// order of its dependencies; their paths under the project folder `root`.
pub fn find(arena: Allocator, c: *const Configuration, top: []const u8, root: []const u8) Error![]const Binary {
    const top_step = topLevel(c, top) orelse return error.NoSuchStep;
    var out: std.ArrayList(Binary) = .empty;
    const seen = try arena.alloc(bool, c.steps.len);
    @memset(seen, false);
    var stack: std.ArrayList(u32) = .empty;
    try stack.append(arena, top_step);
    while (stack.pop()) |i| {
        if (seen[i]) continue;
        seen[i] = true;
        const step = &c.steps[i];
        const deps = step.deps.slice(c);
        // pushed backward, so that they are taken in their order
        var d = deps.len;
        while (d > 0) {
            d -= 1;
            try stack.append(arena, @backingInt(deps[d]));
        }
        if (try binaryOf(arena, c, i, root)) |b| try out.append(arena, b);
    }
    return out.items;
}

/// The index of the top-level step named `name`.
fn topLevel(c: *const Configuration, name: []const u8) ?u32 {
    for (c.steps, 0..) |*s, i| {
        if (s.extended.tag(c) != .top_level) continue;
        if (std.mem.eql(u8, s.name.slice(c), name)) return @intCast(i);
    }
    return null;
}

/// The binary step `i` runs, when it runs one as tests.
fn binaryOf(arena: Allocator, c: *const Configuration, i: u32, root: []const u8) Allocator.Error!?Binary {
    const step = &c.steps[i];
    const run = switch (step.extended.get(c.extra)) {
        .run => |r| r,
        else => return null,
    };
    if (run.flags.stdio != .zig_test) return null;
    const producer = run.producer.value orelse return null;
    const compile_step = producer.ptr(c);
    const compile = switch (compile_step.extended.get(c.extra)) {
        .compile => |k| k,
        else => return null,
    };
    const bin = compile.generated_bin.value orelse return null;
    const base = compile.root_name.slice(c);
    const name = if (rootSource(c, compile)) |src| try arena.print("{s} ({s})", .{ base, src }) else try arena.dupe(u8, base);
    return .{ .name = name, .run_step = i, .compile_step = @backingInt(producer), .bin = @backingInt(bin), .launch = try test_launch.of(arena, c, run, root), .dlls = try test_dlls.of(arena, c, producer) };
}

/// The root source file of a compile step's module, as the build names it.
fn rootSource(c: *const Configuration, compile: Configuration.Step.Compile) ?[]const u8 {
    const module = compile.root_module.get(c);
    const lp = module.root_source_file.unwrap() orelse return null;
    return switch (lp.get(c)) {
        .source_path => |sp| sp.sub_path.slice(c),
        .relative, .generated => null,
    };
}
