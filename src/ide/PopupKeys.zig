//! Whether the popup's question may be answered from the keyboard (#515):
//! only in a frame with a key pressed a moment after the question was
//! first drawn, so that a key meant for something else (one held, queued,
//! or pressed as the question appears) does not answer it. Clicks on its
//! buttons always answer.

const core = @import("../ui/core/__root__.zig");

const PopupKeys = @This();

/// How long after the question is first drawn a key press starts to count.
pub const delay_us: u64 = 250_000;

/// When the question now asked was first drawn; null while none is.
shown_us: ?u64 = null,
/// Whether this frame's events have a key pressed, not repeated,
/// `delay_us` after `shown_us`: the frame whose commands may answer.
armed: bool = false,

/// Looks at a frame's window events before anything takes them; `open`
/// is whether a question is asked.
pub fn watch(self: *PopupKeys, events: *const core.EventList, open: bool) void {
    if (!open) return self.reset();
    self.armed = false;
    const since = self.shown_us orelse return;
    for (events.nodes.items) |n| {
        const ev = n.v;
        if (ev.kind == .press and ev.key != null and !ev.is_repeat and ev.timestamp_us >= since + delay_us) self.armed = true;
    }
}

/// The question is drawn at `now_us`; whether keys may answer it.
pub fn drawn(self: *PopupKeys, now_us: u64) bool {
    if (self.shown_us == null) self.shown_us = now_us;
    return self.armed;
}

/// The question was answered, or is no longer asked: the next one waits
/// its own delay.
pub fn reset(self: *PopupKeys) void {
    self.* = .{};
}
