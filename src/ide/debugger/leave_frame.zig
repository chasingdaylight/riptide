//! Return From Frame, which leaves the selected frame's function at once,
//! with a value or none, and Restart Frame, which has its caller call it
//! again (#869); after gdb's `return` and lldb's `thread return`, and
//! lldb-dap's `restartFrame`. Nothing of the program runs for either: what
//! the function did stays done, and no destructor runs, which the status
//! bar says.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const eval = @import("../../debug/eval/__root__.zig");
const rstd = @import("rstd");
const ui = @import("../../ui/__root__.zig");
const commit_value = @import("commit_value.zig");
const dap_link = @import("dap_link.zig");
const Engine = @import("Engine.zig");
const restart_args = @import("restart_args.zig");
const stepping = @import("stepping.zig");
const watch_views = @import("watch/views.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const RegBlock = rstd.arch.x64.RegBlock;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;
const keys = eval.types.keys;
const kinds = eval.types.kinds;
const ops = eval.types.ops;
const leaving = debug.engine.leaving;
const Returned = debug.engine.returned.Returned;

pub const Kind = enum { return_from_frame, return_from_frame_with_value, restart_frame };

pub const specs = [_]Spec{
    .{ .name = "return_from_frame", .display_name = "Return From Frame", .icon = .step_out, .description = "Leaves the selected frame's function at once, running nothing more of it: no destructor runs, and what it returns is not set.", .search_tags = "leave,pop,force" },
    .{ .name = "return_from_frame_with_value", .display_name = "Return From Frame With Value", .icon = .step_out, .description = "Leaves the selected frame's function at once with the value of an expression, running nothing more of it: no destructor runs.", .search_tags = "leave,pop,force" },
    .{ .name = "restart_frame", .display_name = "Restart Frame", .icon = .redo, .description = "Has the selected frame's function called again with what it was given; what it did stays done.", .search_tags = "again,drop" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// While stopped, not in a crash dump; an adapter has a request for the
/// restart alone.
pub fn status(fr: *const Frame, kind: Kind) Status {
    const d = &fr.debugger;
    if (dap_link.inUse(fr) and (kind != .restart_frame or !dap_link.can(fr, "restart_frame"))) return .{ .enabled = false };
    return .{ .enabled = d.stopped != null and !d.running and !d.onDump() };
}

/// Runs `kind` for the selected frame, with `regs.string` for its value.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    const d = &fr.debugger;
    const io = fr.io orelse return;
    if (dap_link.inUse(fr)) {
        if (kind != .restart_frame) return fr.setStatus("A debug adapter has no request to return from a frame");
        if (try dap_link.restartFrame(fr)) |text| fr.setStatus(text);
        return;
    }
    if (d.running) return fr.setStatus("Must halt before leaving a frame.");
    const s = d.stopped orelse return fr.setStatus("Nothing is stopped");
    if (d.onDump()) return fr.setStatus("Cannot write register values to dump file threads.");
    const e = &(d.engine orelse return);
    const row = d.stack.selectedRow() orelse return fr.setStatus("The call stack is not there yet");
    if (!d.stack.done) return fr.setStatus("The call stack is not there yet");
    if (row.inline_depth != 0) return fr.setStatus("The selected frame is of a function inlined into its caller, which is not left alone");
    const text = std.mem.trim(u8, regs.string, " \t");
    if (kind == .return_from_frame_with_value and text.len == 0) return watch_views.openQuery(fr, regs.tab, .return_from_frame_with_value);
    const caller = for (d.stack.rows) |*r| {
        if (r.unwind_count == row.unwind_count + 1) break r;
    } else return fr.setStatus("Nothing called the selected frame's function");
    const arch = e.ctrl.archOf(s.thread);
    const now = try e.ctrl.regBlock(s.thread);
    // cspell:ignore cetssp
    if (now.cetssp != 0) return fr.setStatus("The program keeps its return addresses in a shadow stack, which is not changed");
    if (debug.engine.kernel_wait.isIn(e.ctrl, s.process, arch, now.rip)) return fr.setStatus("The thread is in a call to Windows, which puts registers back: step out of it first");
    if (kind == .restart_frame and arch != .x64) return fr.setStatus("Restart Frame is for 64-bit programs: a 32-bit function's parameters may be used again");

    // before the frame is gone
    const name = try arena.dupe(u8, if (row.place.procedure.len != 0) row.place.procedure else "the function");
    const to = try arena.dupe(u8, if (caller.place.procedure.len != 0) caller.place.procedure else "its caller");
    var plan: Plan = .{ .regs = caller.regs };
    leaving.clean(&plan.regs, arch);
    const ev = &d.tables.evaluator;
    defer ev.invalidate();
    const why = for (0..max_tries) |i| {
        plan.regs = caller.regs;
        leaving.clean(&plan.regs, arch);
        ev.invalidate();
        const c = try ev.scope(0, watch_views.inputOf(fr));
        const why = try if (kind == .restart_frame) restart_args.put(c, arena, &plan.regs) else plan.leave(e, c, arena, s.process, arch, text);
        // some of the memory was not read yet
        if ((!ev.stale and !ev.pending) or i + 1 == max_tries) break why;
        io.sleep(.fromMilliseconds(5), .awake) catch {};
    } else null;
    if (why) |x| return fr.setStatus(x);
    if (try stepping.moveThread(d, &plan.regs)) |x| return fr.setStatus(x);
    d.into = null;
    d.returns = null;
    d.returned = plan.returned;
    if (d.returned) |*r| r.thread = s.thread;
    d.place_quiet = true;
    fr.setStatus(try if (kind == .restart_frame)
        arena.print("{s} begins again; what it did stays done, and no destructor ran", .{name})
    else
        arena.print("Returned from {s} to {s}; no destructor ran", .{ name, to }));
}

/// How often what an expression needs is read again: half a second.
const max_tries = 100;

const Plan = struct {
    regs: RegBlock,
    returned: ?Returned = null,

    /// `regs`, the caller's, as the selected function leaves them, with the
    /// value of `text` where it is not empty; why it cannot, else null.
    fn leave(self: *Plan, e: *Engine, c: *eval.Ctx, arena: Allocator, process: debug.engine.Handle, arch: Arch, text: []const u8) eval.core.Error!?[]const u8 {
        const p = c.base.primary_dbg_info.rdi;
        const base = c.base.primary_module.vaddr_range.min;
        const voff = c.base.thread_ip_voff;
        if (arch == .x86) self.regs.rsp += try leaving.takenOffStack(e.ctrl, arena, process, p, base, voff) orelse
            return "How the function leaves the stack is not known: its code or its debug information is not there";
        const result = debug.engine.returned.resultOf(p, arch, voff) orelse
            return if (text.len == 0) null else "How the function returns a value is not known";
        self.returned = null;
        if (text.len == 0) {
            // its caller takes one off the x87 registers
            if (result.how == .float_x87) leaving.putValue(&self.regs, arch, .float_x87, 8, 0);
            return null;
        }
        const node = p.element(.type_nodes, result.type_idx);
        const type_key = keys.ext(keys.kindFromRdi(node.kind), result.type_idx, c.base.primary_module.dbg_info_num);
        const plain = try ops.unwrap(c, type_key, ops.Unwrap.modifiers | ops.Unwrap.aliases);
        const kind = keys.kindFromKey(plain);
        const value = if (kinds.isPointerOrRef(kind))
            if (try commit_value.addressFrom(c, text)) |x| x.value else null
        else if ((kind.isBasic() or kind == .@"enum") and result.size <= 8 and result.how != .object)
            try commit_value.castTo(c, arena, plain, text)
        else
            return "A value of the function's type is not given: numbers, enumerators and pointers are";
        const v = (value orelse return try arena.print("Not returned: {s} has no value that the function can return", .{text})).int;
        const low = if (result.size >= 8) v else v & (@as(u64, 1) << @intCast(result.size * 8)) - 1;
        leaving.putValue(&self.regs, arch, result.how, result.size, low);
        self.returned = .{ .thread = .zero, .module_base = base, .type_idx = result.type_idx, .place = .{ .value = low } };
        return null;
    }
};
