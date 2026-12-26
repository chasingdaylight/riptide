//! The debugger's engine: the control thread that launches, runs and
//! stops the debuggees through `rstd.demon`, its entities, the user
//! breakpoints it resolves through the debug-info cache, and the
//! registers, memory, call stacks and thread-local storage of the threads
//! it stops. Ported from the RAD Debugger's `dbg_engine` at d33d0a49 (MIT;
//! Epic Games Tools); it knows nothing of the interface (#231).

const types = @import("types.zig");

pub const Ctrl = @import("Ctrl.zig");
pub const data_traps = @import("data_traps.zig");
pub const export_names = @import("export_names.zig");
pub const entities = @import("entities.zig");
pub const module_info = @import("module_info.zig");
pub const paths = @import("paths.zig");
pub const memory = @import("memory.zig");
pub const tls = @import("tls.zig");
pub const unwind = @import("unwind.zig");
pub const call_stack = @import("call_stack.zig");
pub const trap_net = @import("trap_net.zig");
pub const lines = @import("lines.zig");
pub const resolve = @import("resolve.zig");
pub const returned = @import("returned.zig");
pub const kernel_wait = @import("kernel_wait.zig");
pub const leaving = @import("leaving.zig");
pub const find = @import("find.zig");
pub const step_past = @import("step_past.zig");
pub const step_targets = @import("step_targets.zig");
pub const eval_scope = @import("eval_scope.zig");
pub const exception_codes = @import("exception_codes.zig");
pub const Thrown = @import("thrown.zig").Thrown;

pub const Handle = types.Handle;
pub const isDump = types.isDump;
pub const isRemote = types.isRemote;
pub const gdb_address = @import("remote/address.zig");
pub const MsgId = types.MsgId;
pub const EntityId = types.EntityId;
pub const EntityKind = types.EntityKind;
pub const Breakpoint = types.Breakpoint;
pub const BreakpointFlags = types.BreakpointFlags;
pub const MsgKind = types.MsgKind;
pub const RunFlags = types.RunFlags;
pub const Msg = types.Msg;
pub const Trap = types.Trap;
pub const TrapFlags = types.TrapFlags;
pub const TrapNet = types.TrapNet;
pub const EventKind = types.EventKind;
pub const EventCause = types.EventCause;
pub const ExceptionKind = types.ExceptionKind;
pub const Event = types.Event;
pub const Entity = entities.Entity;
pub const Store = entities.Store;
pub const CallStack = call_stack.CallStack;

test {
    _ = gdb_address;
    _ = kernel_wait;
    _ = leaving;
    _ = step_targets;
    _ = @import("_test/remote.zig");
    _ = @import("_test/engine.zig");
    _ = @import("_test/embedded.zig");
    _ = @import("_test/debug_link.zig");
    _ = @import("_test/stack.zig");
    _ = @import("_test/paths.zig");
    _ = @import("_test/step.zig");
    _ = @import("_test/exceptions.zig");
    _ = @import("_test/symbols.zig");
    _ = @import("_test/attach.zig");
    _ = @import("_test/conditions.zig");
    _ = @import("_test/ignored_hits.zig");
    _ = @import("_test/module_stops.zig");
    _ = @import("_test/environment.zig");
    _ = @import("_test/children.zig");
    _ = @import("_test/export_names.zig");
    _ = @import("_test/data_breakpoints.zig");
    _ = @import("_test/output_order.zig");
    _ = @import("_test/crash_dump.zig");
    _ = @import("_test/crash_dump_wow64.zig");
    _ = @import("_test/kernel_dump.zig");
    _ = @import("_test/wow64.zig");
    _ = @import("_test/find.zig");
    _ = @import("_test/frames.zig");
    _ = @import("_test/parts.zig");
    _ = @import("_test/thrown.zig");
}
