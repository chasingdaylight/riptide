//! The DLLs of the build that a test binary links (#372), whose folders
//! go on its `PATH`, found in the configuration as Zig 0.17.1's build finds
//! them (`addPathForDynLibs` in `Maker/Step/Run.zig`, and
//! `getCompileDependencies` in `Maker/Step/Compile.zig`).

const std = @import("std");

const Allocator = std.mem.Allocator;
const Configuration = std.Build.Configuration;

/// A DLL: the step that makes it and the generated file that is it.
pub const Dll = struct { compile_step: u32, bin: u32 };

/// The Windows DLLs that compile step `start` links, itself or through the
/// steps it links, in `arena`.
pub fn of(arena: Allocator, c: *const Configuration, start: Configuration.Step.Index) Allocator.Error![]const Dll {
    var compiles: std.array_hash_map.Auto(Configuration.Step.Index, void) = .empty;
    try compiles.put(arena, start, {});
    var modules: std.array_hash_map.Auto(Configuration.Module.Index, void) = .empty;
    var i: usize = 0;
    while (i < compiles.count()) : (i += 1) {
        const compile = compileOf(c, compiles.keys()[i]) orelse continue;
        // the modules it imports, each once
        modules.clearRetainingCapacity();
        try modules.put(arena, compile.root_module, {});
        var m: usize = 0;
        while (m < modules.count()) : (m += 1) {
            const mod = modules.keys()[m].get(c);
            for (mod.import_table.get(c).imports.mal.items(.module)) |other| try modules.put(arena, other, {});
            for (0..mod.link_objects.len) |k| switch (mod.link_objects.get(c.extra, k)) {
                .other_step => |s| try compiles.put(arena, s, {}),
                else => {},
            };
        }
    }
    var out: std.ArrayList(Dll) = .empty;
    for (compiles.keys()[1..]) |s| {
        const compile = compileOf(c, s) orelse continue;
        if (!compile.isDynamicLibrary()) continue;
        const target = compile.root_module.get(c).resolved_target.get(c) orelse continue;
        if (target.result.get(c).flags.os_tag != .windows) continue;
        const bin = compile.generated_bin.value orelse continue;
        try out.append(arena, .{ .compile_step = @backingInt(s), .bin = @backingInt(bin) });
    }
    return out.items;
}

fn compileOf(c: *const Configuration, s: Configuration.Step.Index) ?Configuration.Step.Compile {
    return switch (s.ptr(c).extended.get(c.extra)) {
        .compile => |k| k,
        else => null,
    };
}
