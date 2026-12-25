//! The evaluator on the control thread: an evaluation scope for a thread
//! of a process, its memory and registers read at once from the demon, and
//! what a breakpoint's condition, address and log message come to in it. Ported from
//! the RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! (`d_ctrl_thread__eval_scope_begin`, `d_ctrl_eval_space_read` and
//! "evaluate hit stop conditions" of `d_ctrl_thread__run`) at d33d0a49
//! (MIT; Epic Games Tools). Not the reference's: the frame's canonical
//! frame address, which DWARF's locals need and the reference leaves to
//! do; and a variable as a condition is its value, where the reference
//! takes its address, which is never 0.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../eval/__root__.zig");
const resolve = @import("resolve.zig");
const types = @import("types.zig");
const unwind = @import("unwind.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const artifact = rstd.artifact;
const core = eval.core;
const kinds = eval.types.kinds;
const Handle = types.Handle;
const RegBlock = rstd.arch.x64.RegBlock;

/// The most of a value a log message has.
const value_cap = 1024;

const memory_space: core.Space = .{ .kind = core.SpaceKind.first_user_defined };
const register_space: core.Space = .{ .kind = core.SpaceKind.first_user_defined + 1 };

/// What a condition comes to.
pub const Condition = union(enum) {
    zero,
    nonzero,
    /// It has no value, and why.
    failed: []const u8,
};

/// `D_EvalScope`. Made in place, since the evaluator's hooks point at it.
pub const Scope = struct {
    c: *Ctrl,
    process: Handle,
    regs: ?RegBlock = null,
    access: artifact.Access,
    ctx: eval.Ctx,

    /// `d_ctrl_thread__eval_scope_begin`: for `thread` of `process`, or
    /// with no thread for its modules alone. `bps` are the message's: the
    /// modules' debug info is waited for where there are some.
    pub fn begin(s: *Scope, arena: Allocator, c: *Ctrl, process: Handle, thread: Handle, bps: []const types.Breakpoint) core.Error!void {
        s.* = .{ .c = c, .process = process, .access = .init(c.gpa), .ctx = .init(c.gpa) };
        errdefer s.end();
        var tls_base: u64 = 0;
        var cfa: u64 = 0;
        if (!thread.isZero()) {
            var block: RegBlock = .{};
            if (try c.dmn.readRegs(thread, &block)) s.regs = block;
        }
        const ip = if (s.regs) |r| r.rip else 0;
        var modules: std.ArrayList(eval.scope.Module) = .empty;
        const p = c.store.fromHandle(process);
        var it = if (p) |x| x.first else null;
        while (it) |m| : (it = m.next) {
            if (m.kind != .module) continue;
            const path = if (m.childFromKind(.debug_info_path)) |d| d.string else "";
            var mod: eval.scope.Module = .{
                .vaddr_range = .{ .min = m.vaddr_range.min, .max = m.vaddr_range.max },
                .name = m.string,
                .dbg_info_path = path,
                .space = memory_space,
            };
            if (try resolve.rdiForModule(c, &s.access, m, bps)) |r| mod.rdi = r;
            try modules.append(arena, mod);
            if (s.regs != null and m.vaddr_range.min <= ip and ip < m.vaddr_range.max) tls_base = c.dmn.moduleTlsVaddr(thread, m.handle) orelse 0;
        }
        if (s.regs != null) cfa = try unwind.cfaFromThread(c, arena, thread);
        _ = try eval.scope.begin(&s.ctx, arena, .{
            .arch = if (p) |x| x.arch else .null,
            .ip_vaddr = ip,
            .reg_space = register_space,
            .process_space = memory_space,
            .modules = modules.items,
            .spaces = .{ .user = s, .read = readHook },
            .tls_base = tls_base,
            .cfa = cfa,
            // a guess does not decide whether the program stops
            .infer = false,
        }, .{ .type_views = &eval.zig_types.type_views, .hook_fallback = eval.zig_types.hookFromType });
    }

    /// `d_ctrl_thread__eval_scope_end`.
    pub fn end(s: *Scope) void {
        s.ctx.deinit();
        s.access.close(s.c.io);
    }

    /// Whether `text` is not zero in the scope; its reason in `arena`.
    pub fn condition(s: *Scope, arena: Allocator, text: []const u8) core.Error!Condition {
        const p = try eval.bundles.parseFromString(&s.ctx, text);
        // a name defined, not the reference's to refuse: `==` was meant
        if (p.expr.kind == .define) return .{ .failed = "`=` does not compare, `==` does" };
        const e = try eval.bundles.valueEvalFromEval(&s.ctx, try eval.bundles.evalFromString(&s.ctx, text));
        if (try failure(arena, e)) |why| return .{ .failed = why };
        const kind = eval.types.keys.kindFromKey(try eval.types.ops.unwrap(&s.ctx, e.irtree.type_key, eval.types.ops.Unwrap.all_decorative));
        if (kinds.typeGroup(kind) == .other and kind != .@"enum" and kind != .array) return .{ .failed = "it is not a number" };
        // the value's own bytes: the evaluator's arithmetic is on all 64 bits
        const size = eval.types.keys.byteSizeFromKey(&s.ctx, e.irtree.type_key);
        const n: usize = if (size == 0 or size > @sizeOf(core.Value)) 8 else @intCast(size);
        return if (std.mem.allEqual(u8, e.value.bytes[0..n], 0)) .zero else .nonzero;
    }

    /// The log message `text` as a line, in `arena`: each `{expression}` its
    /// value as the Watch view shows it, or `<expression: why it has none>`.
    pub fn message(s: *Scope, arena: Allocator, text: []const u8) core.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        var rest = text;
        while (std.mem.findScalar(u8, rest, '{')) |open| {
            const close = std.mem.findScalarPos(u8, rest, open, '}') orelse break;
            try out.appendSlice(arena, rest[0..open]);
            const expr = std.mem.trim(u8, rest[open + 1 .. close], " \t");
            const e = try eval.bundles.evalFromString(&s.ctx, expr);
            if (try failure(arena, try eval.bundles.valueEvalFromEval(&s.ctx, e))) |why| {
                try out.print(arena, "<{s}: {s}>", .{ expr, why });
            } else try out.appendSlice(arena, try eval.viz.string_iter.valueStringFromEval(&s.ctx, arena, &.{}, e, value_cap));
            rest = rest[close + 1 ..];
        }
        try out.appendSlice(arena, rest);
        try out.append(arena, '\n');
        return out.items;
    }

    /// The address `text` names: a variable's own, else its value; null
    /// where it has none.
    pub fn address(s: *Scope, text: []const u8) core.Error!?u64 {
        const e = try eval.bundles.evalFromString(&s.ctx, text);
        if (e.code != .good or e.msgs.first != null or e.irtree.mode == .null) return null;
        if (e.irtree.mode == .offset and !e.space.eql(memory_space)) return (try eval.bundles.valueEvalFromEval(&s.ctx, e)).value.int;
        return e.value.int;
    }

    /// `d_ctrl_eval_space_read`.
    fn readHook(user: ?*anyopaque, space: core.Space, out: []u8, info: ?*core.SpaceRangeInfo, range: core.Range) bool {
        _ = info;
        const s: *Scope = @ptrCast(@alignCast(user orelse return false));
        if (range.min > range.max or out.len < range.len()) return false;
        const dst = out[0..@intCast(range.len())];
        if (space.eql(memory_space)) return s.c.dmn.read(s.process, range.min, dst) == dst.len;
        if (!space.eql(register_space)) return false;
        const regs = &(s.regs orelse return false);
        const bytes = std.mem.asBytes(regs);
        if (range.max > bytes.len) return false;
        @memcpy(dst, bytes[@intCast(range.min)..@intCast(range.max)]);
        return true;
    }
};

/// Why the evaluation `e` has no value, or null where it has one.
fn failure(arena: Allocator, e: core.Eval) core.Error!?[]const u8 {
    if (e.msgs.first) |m| return try arena.dupe(u8, std.mem.trimEnd(u8, m.text, "."));
    if (e.code != .good) return e.code.displayString();
    return switch (e.irtree.mode) {
        .value => null,
        .offset => "its memory could not be read",
        else => "it has no value",
    };
}
