//! Crash dumps of a 32-bit program (#765): what the engine said of it while
//! it was there, its dumps say too.

const std = @import("std");
const rstd = @import("rstd");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const crash_dump = @import("crash_dump.zig");

const testing = std.testing;
const Harness = harness.Harness;
const program = harness.x86_program;

const Module = struct { name: []const u8, base: u64, exit_process: ?u64 };

/// The modules of `process`, in the order of their addresses.
fn modulesOf(h: *Harness, process: engine.Handle) ![]const Module {
    var out: std.ArrayList(Module) = .empty;
    const handles = handles: {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        var list: std.ArrayList(engine.Handle) = .empty;
        for (try store.ofKind(h.arena(), .module)) |m| if (m.parent) |p| if (p.handle.eql(process)) {
            try list.append(h.arena(), m.handle);
            try out.append(h.arena(), .{ .name = try std.ascii.allocLowerString(h.arena(), std.Io.Dir.path.basenameWindows(m.string)), .base = m.vaddr_range.min, .exit_process = null });
        };
        break :handles list.items;
    };
    for (handles, out.items) |m, *d| d.exit_process = h.ctrl.modules.exportVoff(m, "ExitProcess");
    std.mem.sort(Module, out.items, {}, struct {
        fn less(_: void, a: Module, b: Module) bool {
            return a.base < b.base;
        }
    }.less);
    return out.items;
}

test "engine: the crash dumps of a 32-bit program have its stack, registers, variables and modules" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    try h.launch(program);
    const live = try h.run(&.{.{ .file_path = try h.absolute(program.src), .line = try harness.markedLine(program.src, "count_return") }});
    const text = "{n} {r} {deb_counter} {deb_tls}";
    const want = try crash_dump.values(&h, live, text);
    try testing.expectEqualStrings("1 0 13 5\n", want);
    const regs = try h.ctrl.regBlock(live.entity);
    const stack = try crash_dump.stackOf(&h, live.entity);
    const modules = try modulesOf(&h, live.parent);
    const exception: rstd.demon.Demon.DumpException = .{ .code = 0x4000001f, .address = live.rip_vaddr };
    const small = try crash_dump.write(&h, live, "small.dmp", .{ .thread = live.entity, .exception = exception });
    const folder = try h.absolute(try h.arena().print(".zig-cache/tmp/{s}", .{h.tmp.sub_path}));
    const full = try h.arena().print("{s}/full.dmp", .{folder});
    _ = try h.waitKind(try h.push(.{ .kind = .write_crash_dump, .path = full, .entity = live.entity, .parent = live.parent, .full_memory = true }), .crash_dump_written);
    try crash_dump.killAll(&h);

    for ([_][]const u8{ small, full }) |path| {
        const stop = try crash_dump.open(&h, path);
        try testing.expectEqual(engine.EventCause.interrupted_by_trap, stop.cause);
        try testing.expectEqual(live.rip_vaddr, stop.rip_vaddr);
        try testing.expectEqual(rstd.arch.Arch.x86, h.ctrl.archOf(stop.parent));
        try testing.expectEqual(rstd.arch.Arch.x86, h.ctrl.archOf(stop.entity));
        const got = try h.ctrl.regBlock(stop.entity);
        inline for (.{ "rax", "rcx", "rdx", "rbx", "rsp", "rbp", "rsi", "rdi", "rip" }) |n| try testing.expectEqual(@field(regs, n), @field(got, n));
        try testing.expectEqualSlices(u64, stack, try crash_dump.stackOf(&h, stop.entity));
        try testing.expectEqualStrings(want, try crash_dump.values(&h, stop, text));
        try testing.expectEqualDeep(modules, try modulesOf(&h, stop.parent));
        _ = try h.waitStopped(try h.push(.{ .kind = .detach, .entity = stop.parent }));
    }
}
