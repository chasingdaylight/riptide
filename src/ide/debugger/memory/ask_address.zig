//! The address of an expression that RIPTIDE's evaluator cannot find while a
//! debug adapter debugs, as the adapter has the program's names: asked of it
//! in the selected frame, the answer taken at a later frame (#670).

const std = @import("std");
const debug = @import("../../../debug/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const dap_sets = @import("../dap_sets.zig");

const Allocator = std.mem.Allocator;
const Session = debug.dap.Session;
const Values = debug.dap.Values;

pub const no_address = "The address could not be evaluated.";

/// What the adapter was asked for.
pub const Asked = struct {
    ref: Values.Ref,
    /// Go To Memory's: where the expression's bytes are, not its value.
    of_bytes: bool,
    /// The address of the expression was asked for, not the expression.
    address_of: bool = false,
};

pub const Answer = union(enum) {
    waiting: Asked,
    at: u64,
    /// Why there is none.
    failed: []const u8,
};

/// Asks for the address of `text`; a value the adapter gave without one is
/// asked for by its expression.
pub fn begin(ds: *Session, c: *eval.Ctx, arena: Allocator, text: []const u8, of_bytes: bool) eval.core.Error!Answer {
    const e = try eval.bundles.evalFromString(c, text);
    const entry = dap_sets.entryOf(c, e) orelse return ask(ds, text, of_bytes, false);
    if (entry.expr.len == 0) return .{ .failed = no_address };
    return ask(ds, try addressOf(arena, entry.expr), of_bytes, true);
}

fn addressOf(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    return arena.print("&({s})", .{text});
}

fn ask(ds: *Session, text: []const u8, of_bytes: bool, address_of: bool) Allocator.Error!Answer {
    const id = try ds.evaluate(text) orelse return .{ .failed = no_address };
    return .{ .waiting = .{ .ref = ds.values.ref(id), .of_bytes = of_bytes, .address_of = address_of } };
}

/// The answer to `q`, once it came.
pub fn poll(session: ?*Session, arena: Allocator, q: Asked) Allocator.Error!Answer {
    const ds = session orelse return .{ .failed = no_address };
    // gone once the program went on or another frame was selected
    const e = ds.values.live(q.ref) orelse return .{ .failed = no_address };
    if (e.pending) return .{ .waiting = q };
    if (e.failed) return .{ .failed = try arena.print("The address could not be evaluated: {s}", .{e.value}) };
    if (q.of_bytes and !q.address_of) {
        if (e.address()) |v| return .{ .at = v };
        return ask(ds, try addressOf(arena, e.name), true, true);
    }
    return if (e.number() orelse e.address()) |v| .{ .at = v } else .{ .failed = no_address };
}
