//! The debugger's engine: the control thread that launches, runs and
//! stops the debuggees through `rstd.demon`, its entities, and the user
//! breakpoints it resolves through the debug-info cache. Ported from the
//! RAD Debugger's `dbg_engine` at d33d0a49 (MIT; Epic Games Tools); it
//! knows nothing of the interface (#231).

const types = @import("types.zig");

pub const Ctrl = @import("Ctrl.zig");
pub const entities = @import("entities.zig");
pub const module_info = @import("module_info.zig");
pub const paths = @import("paths.zig");

pub const Handle = types.Handle;
pub const MsgId = types.MsgId;
pub const EntityId = types.EntityId;
pub const EntityKind = types.EntityKind;
pub const Breakpoint = types.Breakpoint;
pub const BreakpointFlags = types.BreakpointFlags;
pub const MsgKind = types.MsgKind;
pub const RunFlags = types.RunFlags;
pub const Msg = types.Msg;
pub const EventKind = types.EventKind;
pub const EventCause = types.EventCause;
pub const Event = types.Event;
pub const Entity = entities.Entity;
pub const Store = entities.Store;

test {
    _ = @import("_test/engine.zig");
    _ = @import("_test/paths.zig");
}
