//! Tests: `debug_adapter: "dbgeng"`, RIPTIDE's own adapter on Windows's
//! Debugger Engine (#705), as `riptide dap dbgeng` with real console
//! programs: one of 64 and one of 32 bits stopped at a breakpoint, their
//! locals, a step and the end, and a crash dump opened, then by RIPTIDE's
//! own engine.

const std = @import("std");
const build_options = @import("build_options");
const eval = @import("../../../debug/eval/__root__.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const dap_test = @import("dap.zig");
const dbg_test = @import("debugger.zig");
const frame_test = @import("../../_test/frame.zig");
const Session = @import("Session.zig");
const Settings = @import("../../../project/Settings.zig");
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

fn absolute(a: std.mem.Allocator, path: []const u8) ![]const u8 {
    const full = try Io.Dir.path.resolveAlloc(a, &.{ try std.process.currentPathAlloc(testing.io, a), path });
    std.mem.replaceScalar(u8, full, '\\', '/');
    return full;
}

fn local(f: *Fixture, a: std.mem.Allocator, name: []const u8, want: []const u8) !void {
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    const rows = try dap_test.rowsWhen(f, a, &view, "query:locals", name, want);
    const r = watch_rows.find(rows, name) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(want, r.value);
}

fn debugged(exe: []const u8) !void {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    f.frame.debugger.dap.own.exe = try absolute(a, build_options.own_dap_exe);
    const line = try engine_harness.markedLine(build_options.debuggee_c_src, "inner_body");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = Settings.file_name, .data = try a.print("debug_adapter: \"dbgeng\"\ntarget: {{ executable: \"{s}\", enabled: 1 }}\nbreakpoint: {{ source_location: \"{s}:{d}\" }}\n", .{ try absolute(a, exe), try absolute(a, build_options.debuggee_c_src), line }) });
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    try f.frame.queue.push("run", .{});
    try dap_test.atLine(&f, line);
    const d = &f.frame.debugger;
    try testing.expectEqualStrings(try a.print("Stopped at a breakpoint at debuggee.c:{d}", .{line}), f.frame.status);
    try testing.expectEqualStrings("deb_inner", d.stack.rows[0].place.procedure);
    try testing.expectEqualStrings("main", d.stack.rows[3].place.procedure);
    try local(&f, a, "v", "3");
    try f.frame.queue.push("step_over", .{});
    try dap_test.atLine(&f, line + 1);
    try local(&f, a, "r", "11");
    try f.frame.queue.push("run", .{});
    try dap_test.stepUntil(&f, dap_test.ended);
    try testing.expectEqualStrings("The program exited with code 13", f.frame.status);
}

test "ide debugger: on Windows's Debugger Engine, a program of 64 bits" {
    try debugged(build_options.debuggee_c_exe);
}

test "ide debugger: on Windows's Debugger Engine, a program of 32 bits" {
    try debugged(build_options.debuggee_x86_exe);
}

test "ide debugger: on Windows's Debugger Engine, a crash dump" {
    var s: Session = undefined;
    try s.init(engine_harness.c_program, "inner_body");
    defer s.deinit();
    const f = &s.f;
    const fr = &f.frame;
    const a = s.arena.allocator();
    try s.stepUntil(dbg_test.stackFound);
    const live = fr.debugger.stopped orelse return error.TestUnexpectedResult;
    const path = try a.print(".zig-cache/tmp/{s}/program.dmp", .{s.tmp.sub_path});
    {
        const file = try s.tmp.dir.createFile(testing.io, "program.dmp", .{});
        defer file.close(testing.io);
        const e = &(fr.debugger.engine orelse return error.TestUnexpectedResult);
        try e.ctrl.machines.writeDump(live.process, file.handle, .{ .thread = live.thread, .exception = .{ .code = 0xc0000094, .address = live.vaddr } });
    }
    try s.kill();
    try s.stepUntil(dap_test.ended);

    const p = if (fr.projects.current) |*p| p else return error.TestUnexpectedResult;
    p.settings.gpa.free(p.settings.debug_adapter);
    p.settings.debug_adapter = "";
    p.settings.debug_adapter = try p.settings.gpa.dupe(u8, "dbgeng");
    fr.debugger.dap.own.exe = try absolute(a, build_options.own_dap_exe);
    try fr.queue.push("open", .{ .string = path });
    try dap_test.atLine(f, s.line);
    try testing.expect(fr.debugger.dap.session != null);
    try testing.expectEqualStrings("deb_inner", fr.debugger.stack.rows[0].place.procedure);
    try local(f, a, "v", "3");
    // it does not run, and stays as it is
    try fr.queue.push("run", .{});
    try f.step();
    try dap_test.atLine(f, s.line);
    try fr.queue.push("kill_all", .{});
    try dap_test.stepUntil(f, dap_test.ended);
    // the second choice
    try fr.queue.push("open_crash_dump_in_engine", .{ .string = path });
    try dap_test.atLine(f, s.line);
    try testing.expect(fr.debugger.dap.session == null and fr.debugger.onDump());
    try fr.queue.push("kill_all", .{});
    try dap_test.stepUntil(f, dap_test.ended);
}
