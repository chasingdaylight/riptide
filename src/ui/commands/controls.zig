//! The commands that become the interface's events: a window manager event
//! passed through, accepting and canceling, moving the cursor or the
//! selection, editing text and moving to the next or previous element.
//! Each is pushed to the events the next build reads.
//!
//! After their entries of `RD_CmdTable` (`src/raddbg/raddbg.mdesk`) and
//! their cases of `rd_frame` (`RD_CmdKind_WMEvent`, the meta controls, the
//! directional movement and text controls and the directionless navigation;
//! `src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. Those for which nothing here takes
//! an event (edit, focus menu, the locks, reordering) are left out.

const std = @import("std");
const core = @import("../core/__root__.zig");
const Queue = @import("Queue.zig");
const Spec = @import("Spec.zig");

const Allocator = std.mem.Allocator;
const Cmd = Queue.Cmd;
const Event = core.Event;
const EventList = core.EventList;
const f = core.event_flag;

/// The commands; each is queued by its tag's name.
pub const Kind = enum {
    wm_event,
    accept,
    cancel,
    move_left,
    move_right,
    move_up,
    move_down,
    move_left_select,
    move_right_select,
    move_up_select,
    move_down_select,
    move_left_chunk,
    move_right_chunk,
    move_up_chunk,
    move_down_chunk,
    move_up_page,
    move_down_page,
    move_up_whole,
    move_down_whole,
    move_left_chunk_select,
    move_right_chunk_select,
    move_up_chunk_select,
    move_down_chunk_select,
    move_up_page_select,
    move_down_page_select,
    move_up_whole_select,
    move_down_whole_select,
    move_home,
    move_end,
    move_home_select,
    move_end_select,
    select_all,
    delete_single,
    delete_chunk,
    backspace_single,
    backspace_chunk,
    copy,
    cut,
    paste,
    insert_text,
    move_next,
    move_prev,
};

/// Their entries, in the reference's order.
pub const specs = [_]Spec{
    .{ .name = "wm_event", .display_name = "OS Event", .list_in_ui = false },
    .{ .name = "accept", .display_name = "Accept", .icon = .check_filled, .description = "Accepts current changes, or answers prompts in the affirmative." },
    .{ .name = "cancel", .display_name = "Cancel", .icon = .x, .description = "Rejects current changes, exits temporary menus, or answers prompts in the negative." },
    .{ .name = "move_left", .display_name = "Move Left", .description = "Moves the cursor or selection left." },
    .{ .name = "move_right", .display_name = "Move Right", .description = "Moves the cursor or selection right." },
    .{ .name = "move_up", .display_name = "Move Up", .description = "Moves the cursor or selection up." },
    .{ .name = "move_down", .display_name = "Move Down", .description = "Moves the cursor or selection down." },
    .{ .name = "move_left_select", .display_name = "Move Left Select", .description = "Moves the cursor or selection left, while selecting." },
    .{ .name = "move_right_select", .display_name = "Move Right Select", .description = "Moves the cursor or selection right, while selecting." },
    .{ .name = "move_up_select", .display_name = "Move Up Select", .description = "Moves the cursor or selection up, while selecting." },
    .{ .name = "move_down_select", .display_name = "Move Down Select", .description = "Moves the cursor or selection down, while selecting." },
    .{ .name = "move_left_chunk", .display_name = "Move Left Chunk", .description = "Moves the cursor or selection left one chunk." },
    .{ .name = "move_right_chunk", .display_name = "Move Right Chunk", .description = "Moves the cursor or selection right one chunk." },
    .{ .name = "move_up_chunk", .display_name = "Move Up Chunk", .description = "Moves the cursor or selection up one chunk." },
    .{ .name = "move_down_chunk", .display_name = "Move Down Chunk", .description = "Moves the cursor or selection down one chunk." },
    .{ .name = "move_up_page", .display_name = "Move Up Page", .description = "Moves the cursor or selection up one page." },
    .{ .name = "move_down_page", .display_name = "Move Down Page", .description = "Moves the cursor or selection down one page." },
    .{ .name = "move_up_whole", .display_name = "Move Up Whole", .description = "Moves the cursor or selection to the beginning of the relevant content." },
    .{ .name = "move_down_whole", .display_name = "Move Down Whole", .description = "Moves the cursor or selection to the end of the relevant content." },
    .{ .name = "move_left_chunk_select", .display_name = "Move Left Chunk Select", .description = "Moves the cursor or selection left one chunk." },
    .{ .name = "move_right_chunk_select", .display_name = "Move Right Chunk Select", .description = "Moves the cursor or selection right one chunk." },
    .{ .name = "move_up_chunk_select", .display_name = "Move Up Chunk Select", .description = "Moves the cursor or selection up one chunk." },
    .{ .name = "move_down_chunk_select", .display_name = "Move Down Chunk Select", .description = "Moves the cursor or selection down one chunk." },
    .{ .name = "move_up_page_select", .display_name = "Move Up Page Select", .description = "Moves the cursor or selection up one page, while selecting." },
    .{ .name = "move_down_page_select", .display_name = "Move Down Page Select", .description = "Moves the cursor or selection down one page, while selecting." },
    .{ .name = "move_up_whole_select", .display_name = "Move Up Whole Select", .description = "Moves the cursor or selection to the beginning of the relevant content, while selecting." },
    .{ .name = "move_down_whole_select", .display_name = "Move Down Whole Select", .description = "Moves the cursor or selection to the end of the relevant content, while selecting." },
    .{ .name = "move_home", .display_name = "Move Home", .description = "Moves the cursor to the beginning of the line." },
    .{ .name = "move_end", .display_name = "Move End", .description = "Moves the cursor to the end of the line." },
    .{ .name = "move_home_select", .display_name = "Move Home Select", .description = "Moves the cursor to the beginning of the line, while selecting." },
    .{ .name = "move_end_select", .display_name = "Move End Select", .description = "Moves the cursor to the end of the line, while selecting." },
    .{ .name = "select_all", .display_name = "Select All", .description = "Selects everything possible." },
    .{ .name = "delete_single", .display_name = "Delete Single", .description = "Deletes a single element to the right of the cursor, or the active selection." },
    .{ .name = "delete_chunk", .display_name = "Delete Chunk", .description = "Deletes a chunk to the right of the cursor, or the active selection." },
    .{ .name = "backspace_single", .display_name = "Backspace Single", .description = "Deletes a single element to the left of the cursor, or the active selection." },
    .{ .name = "backspace_chunk", .display_name = "Backspace Chunk", .description = "Deletes a chunk to the left of the cursor, or the active selection." },
    .{ .name = "copy", .display_name = "Copy", .icon = .clipboard, .description = "Copies the active selection to the clipboard." },
    .{ .name = "cut", .display_name = "Cut", .icon = .clipboard, .description = "Copies the active selection to the clipboard, then deletes it." },
    .{ .name = "paste", .display_name = "Paste", .icon = .clipboard, .description = "Pastes the current contents of the clipboard." },
    .{ .name = "insert_text", .display_name = "Insert Text", .description = "Inserts the text that was used to cause this command.", .list_in_ui = false },
    .{ .name = "move_next", .display_name = "Move Next", .description = "Moves the cursor or selection to the next element." },
    .{ .name = "move_prev", .display_name = "Move Previous", .description = "Moves the cursor or selection to the previous element." },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// Pushes the events of `cmd` to `events`, in `arena`, if it is one of
/// these; false otherwise. `wm_event` passes `regs.event` through and
/// `insert_text` types `regs.string`; a paste leaves its string empty for
/// the frame's clipboard text to fill.
pub fn run(events: *EventList, arena: Allocator, cmd: Cmd) Allocator.Error!bool {
    const kind = std.meta.stringToEnum(Kind, cmd.name) orelse return false;
    switch (kind) {
        .wm_event => if (cmd.regs.event) |ev| {
            _ = try events.push(arena, ev);
        },
        .select_all => {
            _ = try events.push(arena, .{ .kind = .navigate, .delta_unit = .whole, .delta_2s32 = .{ .x = -1, .y = 0 } });
            _ = try events.push(arena, .{ .kind = .navigate, .flags = f.keep_mark, .delta_unit = .whole, .delta_2s32 = .{ .x = 1, .y = 0 } });
        },
        .insert_text => _ = try events.push(arena, .{ .kind = .text, .string = cmd.regs.string }),
        else => _ = try events.push(arena, event(kind)),
    }
    return true;
}

fn nav(flags: core.EventFlags, unit: core.DeltaUnit, x: i32, y: i32) Event {
    return .{ .kind = .navigate, .flags = flags, .delta_unit = unit, .delta_2s32 = .{ .x = x, .y = y } };
}

fn edit(flags: core.EventFlags, unit: ?core.DeltaUnit, x: i32) Event {
    return .{ .kind = .edit, .flags = flags, .delta_unit = unit, .delta_2s32 = .{ .x = x, .y = 0 } };
}

/// The one event of a command that makes one.
fn event(kind: Kind) Event {
    const dir = f.explicit_directional;
    const sec = f.secondary;
    const keep = f.keep_mark;
    const del = f.delete | f.zero_delta_on_select;
    return switch (kind) {
        .wm_event, .select_all, .insert_text => unreachable,
        .accept => .{ .kind = .press, .slot = .accept },
        .cancel => .{ .kind = .press, .slot = .cancel },
        .move_left => nav(f.pick_select_side | f.zero_delta_on_select | dir, .char, -1, 0),
        .move_right => nav(f.pick_select_side | f.zero_delta_on_select | dir, .char, 1, 0),
        .move_up => nav(dir | sec, .char, 0, -1),
        .move_down => nav(dir | sec, .char, 0, 1),
        .move_left_select => nav(keep | dir, .char, -1, 0),
        .move_right_select => nav(keep | dir, .char, 1, 0),
        .move_up_select => nav(keep | dir | sec, .char, 0, -1),
        .move_down_select => nav(keep | dir | sec, .char, 0, 1),
        .move_left_chunk => nav(dir, .word, -1, 0),
        .move_right_chunk => nav(dir, .word, 1, 0),
        .move_up_chunk => nav(dir | sec, .word, 0, -1),
        .move_down_chunk => nav(dir | sec, .word, 0, 1),
        .move_up_page => nav(sec, .page, 0, -1),
        .move_down_page => nav(sec, .page, 0, 1),
        .move_up_whole => nav(sec, .whole, 0, -1),
        .move_down_whole => nav(sec, .whole, 0, 1),
        .move_left_chunk_select => nav(keep | dir, .word, -1, 0),
        .move_right_chunk_select => nav(keep | dir, .word, 1, 0),
        .move_up_chunk_select => nav(keep | dir, .word, 0, -1),
        .move_down_chunk_select => nav(keep | dir, .word, 0, 1),
        .move_up_page_select => nav(keep, .page, 0, -1),
        .move_down_page_select => nav(keep, .page, 0, 1),
        .move_up_whole_select => nav(keep, .whole, 0, -1),
        .move_down_whole_select => nav(keep, .whole, 0, 1),
        .move_home => nav(0, .line, -1, 0),
        .move_end => nav(0, .line, 1, 0),
        .move_home_select => nav(keep, .line, -1, 0),
        .move_end_select => nav(keep, .line, 1, 0),
        .delete_single => edit(del, .char, 1),
        .delete_chunk => edit(del, .word, 1),
        .backspace_single => edit(del, .char, -1),
        .backspace_chunk => edit(del, .word, -1),
        .copy => edit(f.copy | keep, null, 0),
        .cut => edit(f.copy | f.delete, null, 0),
        .paste => .{ .kind = .text, .flags = f.paste },
        .move_next => nav(sec, .char, 0, 1),
        .move_prev => nav(sec, .char, 0, -1),
    };
}
