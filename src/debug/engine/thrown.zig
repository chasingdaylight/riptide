//! What a C++ exception that stops the program threw: the type, by the name
//! the compiler left for `catch`, the object's place, and the text of one
//! that is a `std::exception` with a text of its own. Not the reference's,
//! which says the code alone (#874). Nothing of the program is run, so a
//! `what` of the program's own is not asked.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;

/// The most of a type's name and of a text that is read.
const text_cap = 1024;

/// What a throw left at its stop.
pub const Thrown = struct {
    /// Null where it is not known.
    object: ?u64 = null,
    type_name: []const u8 = "",
    /// What `what` of a `std::exception` says, or the text thrown.
    message: []const u8 = "",

    pub fn dupe(t: Thrown, arena: Allocator) Allocator.Error!Thrown {
        return .{ .object = t.object, .type_name = try arena.dupe(u8, t.type_name), .message = try arena.dupe(u8, t.message) };
    }
};

/// What the exception of `code` with `params` in `process`, of an x64 or
/// x86 program, threw; nothing where it is no C++ exception or not one laid
/// out as those of the known runtimes. In `arena`.
pub fn read(c: *Ctrl, arena: Allocator, process: types.Handle, code: u32, params: []const u64) Allocator.Error!Thrown {
    const p = c.store.fromHandle(process) orelse return .{};
    const m: Memory = .{ .c = c, .arena = arena, .process = process, .pointer_size = if (p.arch == .x86) 4 else 8 };
    var t = switch (code) {
        msvc_throw => try msvc(m, params),
        gnu_throw => try gnu(m, params),
        else => return .{},
    } orelse return .{};
    const object = t.object orelse return t;
    for ([_][]const u8{ "const char *", "char const *", "char *" }) |of_text| {
        if (std.mem.eql(u8, t.type_name, of_text)) t.message = try m.textAt(m.pointer(object)) orelse "";
    }
    return t;
}

/// MSVC's `throw`, and that of GCC and Clang on MinGW (`STATUS_GCC_THROW`).
pub const msvc_throw: u32 = 0xe06d7363;
pub const gnu_throw: u32 = 0x20474343;

/// The program's memory; what cannot be read is null.
const Memory = struct {
    c: *Ctrl,
    arena: Allocator,
    process: types.Handle,
    pointer_size: u8,

    fn int(m: Memory, comptime T: type, at: ?u64) ?T {
        var bytes: [@sizeOf(T)]u8 = undefined;
        const from = at orelse return null;
        if (from == 0 or m.c.read(m.process, from, &bytes) != bytes.len) return null;
        return std.mem.readInt(T, &bytes, .little);
    }

    fn pointer(m: Memory, at: ?u64) ?u64 {
        return if (m.pointer_size == 4) m.offset(at) else m.int(u64, at);
    }

    fn offset(m: Memory, at: ?u64) ?u64 {
        return m.int(u32, at) orelse return null;
    }

    /// The text up to its zero, or as much as is read of it.
    fn textAt(m: Memory, at: ?u64) Allocator.Error!?[]const u8 {
        const from = at orelse return null;
        if (from == 0) return null;
        const out = try m.arena.alloc(u8, text_cap);
        var n: usize = 0;
        while (n < out.len) {
            // to the end of a page, after which there may be nothing
            const here = from +% n;
            const size: usize = @intCast(@min(out.len - n, page - here % page));
            if (m.c.read(m.process, here, out[n..][0..size]) != size) break;
            if (std.mem.findScalar(u8, out[n..][0..size], 0)) |end| return out[0 .. n + end];
            n += size;
        }
        return if (n == 0) null else out[0..n];
    }
};

const page = 4096;

fn plus(at: ?u64, off: u64) ?u64 {
    return (at orelse return null) +% off;
}

/// `_CxxThrowException`: a magic number, the object, its `ThrowInfo` and, in
/// 64-bit programs, the base of the image that the offsets in it are from
/// (as in the reference's `msvc_crt.h`).
fn msvc(m: Memory, params: []const u64) Allocator.Error!?Thrown {
    const is_64 = m.pointer_size == 8;
    if (params.len < @as(usize, if (is_64) 4 else 3) or params[0] & 0x1fff_ff00 != 0x1993_0500) return null;
    const object = params[1];
    // both are 0 where `throw;` throws the last one again
    if (object == 0 or params[2] == 0) return null;
    const base = if (is_64) params[3] else 0;
    const catchable = plus(m.offset(params[2] +% 12), base);
    const count = m.int(u32, catchable) orelse return null;
    var out: Thrown = .{ .object = object };
    for (0..@min(count, max_bases)) |i| {
        const ty = plus(m.offset(plus(catchable, 4 + 4 * i)), base);
        const descriptor = plus(m.offset(plus(ty, 4)), base);
        const raw = try m.textAt(plus(descriptor, 2 * @as(u64, m.pointer_size))) orelse break;
        if (i == 0) out.type_name = try rstd.windows.undecorate.typeName(m.arena, raw) orelse raw;
        if (!std.mem.eql(u8, raw, ".?AVexception@std@@")) continue;
        const off = m.int(i32, plus(ty, 8)) orelse break;
        const virtual = m.int(i32, plus(ty, 12)) orelse break;
        if (virtual != -1) break;
        // `__std_exception_data` after the table of its methods
        const at = object +% @as(u64, @bitCast(@as(i64, off))) +% m.pointer_size;
        out.message = try m.textAt(m.pointer(at)) orelse "";
        break;
    }
    return out;
}

/// The most bases of a type that are looked through.
const max_bases = 32;

/// `_Unwind_RaiseException`: the `_Unwind_Exception` at the end of what
/// GCC's and Clang's runtimes keep of an exception, which the object follows
/// (`__cxa_exception`); both have the same things at the same places before
/// it. A 32-bit program does not raise one through Windows.
fn gnu(m: Memory, params: []const u64) Allocator.Error!?Thrown {
    if (params.len < 1 or m.pointer_size != 8) return null;
    const header = params[0];
    const class = m.int(u64, header) orelse return null;
    // cspell:ignore CLNGC GNUCC
    // `CLNGC++` or `GNUCC++`, and 1 after it where another one is thrown again
    if (class >> 8 & 0xffffff != 0x432b2b) return null;
    const ty = m.pointer(header -% 80) orelse return null;
    const is_again = class & 0xff == 1;
    const is_clang = class >> 32 == 0x434c4e47;
    var out: Thrown = .{ .object = if (!is_again) header +% 64 else if (is_clang) m.pointer(header -% 88) else null };
    const raw = try m.textAt(m.pointer(ty +% 8)) orelse return null;
    out.type_name = try rstd.itanium.typeName(m.arena, raw) orelse raw;
    const object = out.object orelse return out;
    var left: u32 = max_bases;
    // a pointer to the text after the table of its methods
    if (try stdError(m, ty, &left)) |off| out.message = try m.textAt(m.pointer(object +% off +% 8)) orelse "";
    return out;
}

/// Where in a `ty` its `std::runtime_error` or `std::logic_error` is, which
/// keep a text; null where it has none.
fn stdError(m: Memory, ty: u64, left: *u32) Allocator.Error!?u64 {
    if (left.* == 0) return null;
    left.* -= 1;
    const name = try m.textAt(m.pointer(ty +% 8)) orelse return null;
    for ([_][]const u8{ "St13runtime_error", "St11logic_error" }) |known| if (std.mem.eql(u8, name, known)) return 0;
    // the class of the `type_info` itself says how its bases are written
    const kind = try m.textAt(m.pointer(plus(m.pointer((m.pointer(ty) orelse return null) -% 8), 8))) orelse return null;
    if (std.mem.endsWith(u8, kind, "__si_class_type_infoE")) return stdError(m, m.pointer(ty +% 16) orelse return null, left);
    if (!std.mem.endsWith(u8, kind, "__vmi_class_type_infoE")) return null;
    const count = m.int(u32, ty +% 20) orelse return null;
    for (0..@min(count, max_bases)) |i| {
        const at = ty +% 24 +% 16 * i;
        const flags = m.int(i64, at +% 8) orelse return null;
        // a virtual base's place is in the object's own table
        if (flags & 1 != 0) continue;
        const off = try stdError(m, m.pointer(at) orelse return null, left) orelse continue;
        return @as(u64, @bitCast(flags >> 8)) +% off;
    }
    return null;
}
