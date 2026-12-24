//! A parameter as its function began, by the calls DWARF lists: rstd's
//! optimized program stopped in a function, with what the caller's frame
//! would have.

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;
const s = @import("stopped.zig");

const testing = std.testing;
const rdi = rstd.rdi;
const location = rdi.location;
const EvalOp = rdi.eval.EvalOp;
const Frame = eval.entry_values.Frame;

/// `image`'s sections where a loader puts them.
fn load(f: *Fixture, p: *Process, image: []const u8) !void {
    const info: rstd.pe.BinInfo = try .init(f.a(), image);
    for (info.sections) |sec| {
        const size = @min(sec.size_of_raw_data, sec.virtual_size);
        try p.poke(f.a(), s.module_base + sec.virtual_address, image[sec.pointer_to_raw_data..][0..size]);
    }
}

/// Where in `proc` its parameter `name` is only what the caller gave.
fn whereGiven(p: *const rdi.Parsed, proc: []const u8, name: []const u8) !u64 {
    const scope = p.element(.scopes, rdi.lookup.procedureFromName(p, proc).root_scope_idx);
    const locals = p.table(.local_variables).sub(scope.local_first, scope.local_count);
    for (0..@intCast(locals.len)) |i| {
        const local = locals.get(i);
        if (!std.mem.eql(u8, p.stringFromIdx(local.name_string_idx), name)) continue;
        for (0..@intCast(location.setCount(local.location))) |k| {
            const e = p.element(.locations_set_elements, location.setFirstIndex(local.location) + k);
            if (location.kind(e.location) != .val_bytecode_stream) continue;
            const code = p.table(.locations_bytecode_data).data[@intCast(location.bytecodeDataOff(e.location))..];
            if (code[0] == @backingInt(EvalOp.call_site_value)) return e.voff_first;
        }
    }
    return error.NotGiven;
}

/// The address after the call in `caller` of `callee`.
fn returnAfterCall(f: *Fixture, caller: []const u8, callee: []const u8) !u64 {
    const p = &f.parsed;
    const to = p.firstVoffFromProcedure(rdi.lookup.procedureFromName(p, callee));
    const from = rdi.lookup.procedureFromName(p, caller);
    const t: rdi.call_sites.Table = .init(p);
    for (0..@intCast(t.sites.len)) |i| {
        const voff = t.sites.get(i).return_voff;
        if (p.procedureFromVoff(voff - 1).root_scope_idx != from.root_scope_idx) continue;
        var code: [5]u8 = undefined;
        if (!f.c.spaceRead(Process.memory, &code, null, .{ .min = s.module_base + voff - 5, .max = s.module_base + voff })) continue;
        if (code[0] != 0xE8) continue;
        if (voff +% @as(u64, @bitCast(@as(i64, std.mem.readInt(i32, code[1..5], .little)))) == to) return s.module_base + voff;
    }
    return error.NoSuchCall;
}

/// Stopped in dw_split, called from main after `ret`, whose registers are
/// `p`'s.
fn stopIn(f: *Fixture, p: *Process, ip: u64, ret: u64) !void {
    const frames = [_]Frame{
        .{ .ip_vaddr = ip, .in_call = false, .cfa = s.stack, .reg_space = Process.registers },
        .{ .ip_vaddr = ret, .in_call = true, .cfa = s.stack + 0x100, .reg_space = Process.registers },
    };
    try s.stopWithFrames(f, p, ip, .{}, &frames);
}

test "C, optimized: a parameter as the caller gave it" {
    var f: Fixture = undefined;
    try f.initDwarf(bins.dwarf5_opt_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try load(&f, &p, bins.dwarf5_opt_c_image);
    const ip = s.module_base + try whereGiven(&f.parsed, "dw_split", "first");
    try s.stop(&f, &p, ip);
    // nothing is known of the caller
    const nobody = try s.message(&f, "first");
    try testing.expect(std.mem.startsWith(u8, nobody, "Could not find location info"));

    // dw_split(argc, 2): argc is in a register main keeps
    const ret = try returnAfterCall(&f, "main", "dw_split");
    const table: rdi.call_sites.Table = .init(&f.parsed);
    const loc = table.find(ret - s.module_base, @backingInt(rdi.regs.RegCodeX64.rcx)) orelse return error.NoValue;
    const code = f.parsed.table(.locations_bytecode_data).data[@intCast(location.bytecodeDataOff(loc))..];
    try testing.expectEqual(@backingInt(EvalOp.reg_read), code[0]);
    const argc: rdi.regs.RegCodeX64 = @fromBackingInt(code[1]);
    p.setReg(argc.name(), 14);
    try stopIn(&f, &p, ip, ret);
    try s.expectUint(&f, "first", 14);
    try s.expectUint(&f, "first + 1", 15);
    try s.expectType(&f, "first", "long long");

    // the caller's register is one its call lost, as GCC writes it: from
    // the code instead, which says that it was argc's
    try testing.expect(!(try s.value(&f, "first")).inferred);
    const at = code.ptr - f.file.ptr;
    f.file[at + 1] = @backingInt(rdi.regs.RegCodeX64.rdx);
    p.setReg("rdx", 22);
    try stopIn(&f, &p, ip, ret);
    try s.expectUint(&f, "first", 14);
    try testing.expect((try s.value(&f, "first")).inferred);
    f.file[at + 1] = @backingInt(argc);

    // a call of another function: one between them went on by a jump
    try stopIn(&f, &p, ip, try returnAfterCall(&f, "main", "dw_sum"));
    _ = try s.message(&f, "first");
    // no call there at all
    try stopIn(&f, &p, ip, ret + 1);
    _ = try s.message(&f, "first");
}
