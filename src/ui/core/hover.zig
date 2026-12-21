//! The end of a build's text work: the text of the box copied from, for
//! the clipboard, and the truncated text under the mouse, kept to show
//! whole after a moment.
//!
//! After the "clipboard commits" and "hovering possibly-truncated drawn
//! text" parts of `ui_end_build` (`src/ui/ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const base = @import("base.zig");
const Box = @import("Box.zig");
const State = @import("State.zig");

const Allocator = std.mem.Allocator;
const flag = Box.flag;

/// The text of the box copied from and its descendants, joined by spaces,
/// for the clipboard (`output.clipboard_text`).
pub fn clipboardCommit(self: *State) Allocator.Error!void {
    const box = self.boxFromKey(self.clipboard_copy_key) orelse return;
    const arena = self.buildArena();
    var out: std.ArrayList(u8) = .empty;
    var any = false;
    var it: ?*Box = box;
    while (it) |b| : (it = b.recDfPre(box).next) {
        if (b.has(flag.draw_text) and b.has(flag.has_display_string) and b.font != self.iconFont()) {
            if (any) try out.append(arena, ' ');
            try out.appendSlice(arena, b.displayString());
            any = true;
        }
    }
    if (any) self.output.clipboard_text = out.items;
}

/// Keeps the text of the truncated text box under the mouse, when nothing
/// is active.
pub fn stringHover(self: *State, root: *Box) Allocator.Error!void {
    for (self.active_box_key) |k| if (!k.isZero()) return;
    const found = try findHovered(self, root);
    if (!found) {
        _ = self.string_hover_arena.reset(.retain_capacity);
        self.string_hover_build_index = 0;
        self.string_hover_string = "";
        self.string_hover_fstrs = .empty;
    }
    if (found and !self.stringHoverActive()) self.is_animating = true;
}

fn findHovered(self: *State, root: *Box) Allocator.Error!bool {
    var it: ?*Box = root;
    while (it) |box| {
        const rec = box.recDfPre(root);
        // the box and the ancestors the walk leaves
        var b_it: ?*Box = box;
        var pop_idx: i32 = 0;
        while (b_it) |b| : ({
            b_it = b.parent;
            pop_idx += 1;
        }) {
            if (pop_idx > rec.pop_count) break;
            if (b.has(flag.draw_text) and !b.has(flag.disable_text_trunc)) {
                const rect = b.clippedRect();
                const text_pos = self.textPosition(b);
                const dim = b.display_fruns.dim;
                const truncated = dim.x + text_pos.x > rect.max.x;
                const hover_rect: base.Bounds = .{
                    .min = .{ .x = text_pos.x, .y = rect.min.y },
                    .max = .{ .x = @min(text_pos.x + dim.x, rect.max.x), .y = rect.max.y },
                };
                if (truncated and base.contains(hover_rect, self.mouse) and !b.has(flag.disable_truncated_hover)) {
                    const display = b.displayString();
                    // the reference compares the size of the walk's box, not the text's
                    if (!std.mem.eql(u8, display, self.string_hover_string) or box.font_size != self.string_hover_size) {
                        _ = self.string_hover_arena.reset(.retain_capacity);
                        const a = self.string_hover_arena.allocator();
                        self.string_hover_string = try a.dupe(u8, display);
                        self.string_hover_size = box.font_size;
                        self.string_hover_fstrs = try b.display_fstrs.copy(a);
                        self.string_hover_begin_us = self.input.now_us;
                    }
                    self.string_hover_build_index = self.build_index;
                    return true;
                }
            }
            if (b != box and b.key.eql(self.hot_box_key)) return false;
            if (b != box and base.contains(b.rect, self.mouse) and b.has(flag.draw_text)) return false;
        }
        it = rec.next;
    }
    return false;
}
