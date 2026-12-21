//! The interface core: an immediate-mode tree of boxes rebuilt each frame,
//! with keys that keep a box's state across frames, stacks of implicit
//! parameters, layout, interaction, focus navigation and animation. A port
//! of the RAD Debugger's `src/ui/ui_core.h`, `ui_core.c` and `ui.mdesk`,
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools. There is no global state: a `State` is a value its methods act
//! on, and what the reference asks the window manager is the frame's input
//! (`FrameInput`) and output (`FrameOutput`).

const base = @import("base.zig");
const event = @import("event.zig");
const key = @import("key.zig");
const size = @import("size.zig");
const txt_op = @import("txt_op.zig");

pub const wm = @import("wm.zig");

pub const Axis2 = base.Axis2;
pub const Side = base.Side;
pub const RangeU64 = base.RangeU64;
pub const RangeI64 = base.RangeI64;
pub const FuzzyMatchRanges = base.FuzzyMatchRanges;

pub const Key = key.Key;
pub const hashPart = key.hashPart;
pub const displayPart = key.displayPart;

pub const SizeKind = size.SizeKind;
pub const Size = size.Size;
pub const ScrollPt = size.ScrollPt;
pub const ScrollPt2 = size.ScrollPt2;

pub const MouseButton = event.MouseButton;
pub const PermissionFlags = event.PermissionFlags;
pub const permission = event.permission;
pub const EventKind = event.EventKind;
pub const ActionSlot = event.ActionSlot;
pub const EventFlags = event.EventFlags;
pub const event_flag = event.event_flag;
pub const DeltaUnit = event.DeltaUnit;
pub const Event = event.Event;
pub const EventNode = event.EventNode;
pub const EventList = event.EventList;

pub const TxtOp = txt_op.TxtOp;
pub const charIsScanBoundary = txt_op.charIsScanBoundary;
pub const scannedColumnFromColumn = txt_op.scannedColumnFromColumn;
pub const singleLineTxtOpFromEvent = txt_op.singleLineTxtOpFromEvent;
pub const pushStringReplaceRange = txt_op.pushStringReplaceRange;

test {
    _ = @import("_test/types.zig");
    _ = @import("_test/txt_op.zig");
}
