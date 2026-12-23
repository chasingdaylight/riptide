//! Download Debug Info (#427): the debug info of the module at the
//! selected frame's address fetched from the symbol servers into the
//! symbol cache, though downloads are off or a server lacked it before,
//! and opened as the module's. Not the reference's, whose
//! `load_debug_info` opens a file the user names.
// cspell:ignore vaddr

const std = @import("std");
const rstd = @import("rstd");
const place_mod = @import("place.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;

pub fn run(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    const s = d.stopped orelse return fr.setStatus("Nothing is stopped");
    const e = if (d.engine) |*e| e else return fr.setStatus("The debugger is not there");
    const sym = if (e.di.symbols) |*p| p else return fr.setStatus("There is no symbol cache");
    const vaddr = if (d.stack.selectedRow()) |r| r.vaddr else s.vaddr;
    const at = blk: {
        const store = e.ctrl.lockEntities();
        defer e.ctrl.unlockEntities();
        const p = store.fromHandle(s.process) orelse return fr.setStatus("No module there");
        const m = p.moduleFromVaddr(vaddr) orelse return fr.setStatus("No module there");
        break :blk .{ .handle = m.handle, .name = try arena.dupe(u8, std.Io.Dir.path.basename(m.string)) };
    };
    if (try place_mod.moduleOf(e, arena, s.process, vaddr)) |m| if (!m.key.isZero()) {
        var access: rstd.artifact.Access = .init(e.ctrl.gpa);
        defer access.close(e.ctrl.io);
        if (try e.di.rdiFromKey(&access, m.key, true, 0) != null) return fr.setStatus(try arena.print("{s} has its debug info", .{at.name}));
    };
    const info = try e.ctrl.modules.get(arena, at.handle);
    if (info.dbg_name.len == 0) return fr.setStatus(try arena.print("{s} names no debug info", .{at.name}));
    const places = try sym.places(arena, info.dbg_name, info.dbg_guid, info.dbg_age);
    if (!try sym.ask(places.cache)) return fr.setStatus("There is no symbol cache");
    try d.setModuleDebugInfoPath(at.handle, places.cache);
    fr.setStatus(try arena.print("Asked for the debug info of {s}", .{at.name}));
}
