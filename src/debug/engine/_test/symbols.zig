//! A module whose PDB is nowhere on the disk, its debug info fetched from
//! a symbol server on the loopback as it loads, and a breakpoint in it
//! resolved through what came (#387). The program is a copy of the C test
//! program whose debug directory names a PDB that is not there; the server
//! serves the real one under that name. Nothing is downloaded from
//! elsewhere: the system's modules are asked of the same server, which
//! has none of them.
// cspell:ignore debuggee vaddr

const std = @import("std");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");
const fake = @import("../../info/_test/fake_symbol_server.zig");

const testing = std.testing;
const Io = std.Io;
const Harness = harness.Harness;
const c_program = harness.c_program;
const markedLine = harness.markedLine;

test "engine: a missing PDB fetched from a symbol server, and a breakpoint resolved in it" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const pdb = try Io.Dir.cwd().readFileAlloc(io, try std.mem.concat(a, u8, &.{ c_program.exe[0 .. c_program.exe.len - ".exe".len], ".pdb" }), a, .limited(64 << 20));
    var server: fake.Server = undefined;
    try server.start("/s/debuggee_q.pdb/*/debuggee_q.pdb", pdb);
    defer server.deinit();

    var h: Harness = undefined;
    try h.initWith(.{ .path = &.{try server.url(a, "s")} });
    defer h.deinit();
    // the copy names `debuggee_q.pdb`, a file of the same name's length
    const image = try Io.Dir.cwd().readFileAlloc(io, c_program.exe, a, .limited(64 << 20));
    const at = std.mem.findLast(u8, image, "debuggee_c.pdb") orelse return error.TestUnexpectedResult;
    image[at + "debuggee_".len] = 'q';
    try h.tmp.dir.writeFile(io, .{ .sub_path = "debuggee_c.exe", .data = image });
    const exe = try h.absolute(try a.print(".zig-cache/tmp/{s}/debuggee_c.exe", .{h.tmp.sub_path}));

    _ = try h.push(.{ .kind = .launch, .cmd_line = &.{exe}, .no_window = true, .job = h.job.handle });
    const line = try markedLine(c_program.src, "inner_body");
    const stop = try h.run(&.{.{ .file_path = try h.absolute(c_program.src), .line = line }});
    try testing.expectEqual(engine.EventCause.user_breakpoint, stop.cause);
    const got = try h.lineOf(stop.parent, stop.rip_vaddr);
    try testing.expectEqual(line, got.line);

    // the server was asked for it by its name, GUID and age
    server.mutex.lockUncancelable(io);
    defer server.mutex.unlock(io);
    var asked = false;
    for (server.asked.items) |p| {
        if (std.mem.startsWith(u8, p, "/s/debuggee_q.pdb/") and std.mem.endsWith(u8, p, "/debuggee_q.pdb")) asked = true;
    }
    try testing.expect(asked);
}
