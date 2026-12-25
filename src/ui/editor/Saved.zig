//! What an editor keeps from frame to frame as plain data, for the
//! interface's next code to make it from again (#786): where it is
//! scrolled to, where it is about to go, and the folds closed. The cursors
//! are the buffer's. Every field has a default, for a form written before
//! the field was there.

const std = @import("std");
const core = @import("../core/__root__.zig");
const folds = @import("folds.zig");
const State = @import("view.zig").State;

const Allocator = std.mem.Allocator;

const Saved = @This();

scroll: core.ScrollPt2 = .{},
center_cursor: bool = false,
contain_cursor: bool = false,
initial_center: bool = false,
goto_line: u64 = 0,
goto_column: u64 = 0,
/// The first rows of the folds closed, and the buffer's version and line
/// count they are for.
closed: []const u64 = &.{},
version: u64 = 0,
lines: u64 = 0,

/// `state` as data, in `arena`.
pub fn take(arena: Allocator, state: *const State) Allocator.Error!Saved {
    return .{
        .scroll = state.scroll,
        .center_cursor = state.center_cursor,
        .contain_cursor = state.contain_cursor,
        .initial_center = state.initial_center,
        .goto_line = state.goto_line,
        .goto_column = state.goto_column,
        .closed = try arena.dupe(u64, state.closed.items()),
        .version = state.closed.version,
        .lines = state.closed.lines,
    };
}

/// The state `self` stands for. The editor's next frame opens what is no
/// fold of its text (`folds.Closed.settle`).
pub fn make(self: *const Saved) State {
    var state: State = .{
        .scroll = self.scroll,
        .center_cursor = self.center_cursor,
        .contain_cursor = self.contain_cursor,
        .initial_center = self.initial_center,
        .goto_line = self.goto_line,
        .goto_column = self.goto_column,
    };
    for (self.closed[0..@min(self.closed.len, folds.max_closed)]) |row| {
        if (!state.closed.has(row)) state.closed.toggle(row);
    }
    state.closed.version = self.version;
    state.closed.lines = self.lines;
    return state;
}
