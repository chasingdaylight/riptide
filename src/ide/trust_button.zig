//! The shield at the status bar's end (#588): plain while RIPTIDE asks
//! before an agent acts, with a red X over it while the project is trusted
//! and its agents act without asking. A click asks whether to change it.

const std = @import("std");
const trust = @import("trust.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const icons = ui.icons;
const widgets = ui.widgets;

pub const key = "###trust_project";

/// Whether the shield has its X: the project is trusted, and the user's
/// settings let its agents do something without asking.
pub fn open(fr: *const Frame) bool {
    return trust.allowance(fr) != null and trust.trusted(fr);
}

/// Builds the button; nothing while no project is open.
pub fn build(fr: *Frame, s: *core.State) core.Error!void {
    const p = if (fr.projects.current) |*p| p else return;
    const crossed = open(fr);
    _ = try s.setNext(.pref_width, s.em(3, 1));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    const box = try s.buildBoxFromString(flag.clickable | flag.draw_hot_effects | flag.draw_active_effects, key);
    {
        _ = try s.push(.parent, box);
        defer _ = s.pop(.parent);
        _ = try s.push(.text_alignment, .center);
        defer _ = s.pop(.text_alignment);
        // what is built first is drawn on top
        if (crossed) {
            _ = try s.setNextTag("bad");
            try icon(s, .x, 1.1);
        }
        try icon(s, .shield, 1.6);
    }
    const sig = s.signalFromBox(box);
    if (sig.hovering()) try tip(s, box, fr, p.settings.agent_settings != .none, crossed);
    if (sig.clicked()) try trust.ask(fr);
}

/// `kind` in the middle of the button, `scale` times the text's size.
fn icon(s: *core.State, kind: icons.Kind, scale: f32) core.Error!void {
    _ = try s.setNext(.font_size, (s.top(.font_size) * scale));
    _ = try s.setNext(.fixed_x, 0);
    _ = try s.setNext(.fixed_y, 0);
    _ = try s.setNext(.pref_width, .pct(1, 1));
    _ = try s.setNext(.pref_height, .pct(1, 1));
    try icons.setNextFont(s);
    const box = try s.buildBoxFromString(flag.draw_text | flag.floating, "");
    try s.equipDisplayString(box, icons.text(kind));
}

fn tip(s: *core.State, box: *core.Box, fr: *const Frame, ignored: bool, crossed: bool) core.Error!void {
    const arena = s.buildArena();
    try s.tooltipBegin();
    s.tooltip_anchor_key = box.key;
    const lines = [_][]const u8{
        if (crossed)
            try arena.print("This project is trusted: agents {s} without asking.", .{trust.allowance(fr) orelse ""})
        else if (trust.trusted(fr))
            "This project is trusted. RIPTIDE still asks before an agent acts, until you turn that off in User Settings."
        else
            "RIPTIDE asks before an agent runs a command or controls the debugger.",
        if (trust.trusted(fr)) "Click to stop trusting it." else "Click to trust this project.",
        if (ignored) "The project's file sets this for itself, which is ignored." else "",
    };
    for (lines) |line| {
        if (line.len == 0) continue;
        _ = try s.setNext(.pref_width, .textDim(10, 1));
        _ = try widgets.label(s, line);
    }
    try s.tooltipEnd();
}
