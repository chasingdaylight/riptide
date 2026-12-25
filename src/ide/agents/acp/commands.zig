//! The commands of the Agent tabs (#467): New Agent Session opens an
//! Agent tab and starts its agent there (the one agent known, or the one
//! chosen from the list); Continue Agent Session
//! lists an agent's earlier ones (`sessions.zig`); Cancel Agent Turn and Restart Agent act on an
//! Agent tab, or on the one that last had the focus, as Set Agent Option
//! does (`options.zig`) and the commands that attach to its prompt
//! (`attach.zig`).

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const file_tabs = @import("../../file_tabs.zig");
const Agents = @import("Agents.zig");
const attach = @import("attach.zig");
const options = @import("options.zig");
const sessions = @import("sessions.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;

pub const Kind = enum { new_agent_session, continue_agent_session, cancel_agent_turn, restart_agent, set_agent_option, attach_file_to_agent, attach_clipboard_image_to_agent };

pub const specs = [_]Spec{
    .{ .name = "new_agent_session", .display_name = "New Agent Session", .icon = .terminal, .description = "Opens an Agent tab with a coding agent of the Agent Client Protocol, in the project's folder.", .search_tags = "agent,acp,opencode,claude,chat,ai" },
    .{ .name = "continue_agent_session", .display_name = "Continue Agent Session", .icon = .terminal, .description = "Lists an agent's sessions in the project's folder, the last used first, and takes the one chosen up again in an Agent tab.", .search_tags = "agent,acp,resume,load,history,sessions" },
    .{ .name = "cancel_agent_turn", .display_name = "Cancel Agent Turn", .icon = .x, .description = "Stops what the agent of an Agent tab is doing.", .search_tags = "agent,acp,stop,cancel" },
    .{ .name = "restart_agent", .display_name = "Restart Agent", .icon = .redo, .description = "Starts the agent of an Agent tab again, in a new session.", .search_tags = "agent,acp,restart" },
    .{ .name = "set_agent_option", .display_name = "Set Agent Option", .icon = .gear, .description = "Lists what the agent of an Agent tab lets be chosen: its mode, its model and others.", .search_tags = "agent,acp,mode,model,option,config" },
    .{ .name = "attach_file_to_agent", .display_name = "Attach File to Agent", .icon = .file_outline, .description = "Attaches a file of the project's, or an image file, to an Agent tab's prompt.", .search_tags = "agent,acp,attach,file,image,context" },
    .{ .name = "attach_clipboard_image_to_agent", .display_name = "Attach Clipboard Image to Agent", .icon = .clipboard, .description = "Attaches the clipboard's image to an Agent tab's prompt.", .search_tags = "agent,acp,attach,image,paste,screenshot" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The lister's tag for the agents to choose from.
pub const agents_tag = "acp_agents";

pub fn run(fr: *Frame, kind: Kind, tab: u64, string: []const u8, opener: ui.core.Key, arena: Allocator) Allocator.Error!void {
    switch (kind) {
        .new_agent_session => {
            const all = try fr.acp.profiles.all(arena);
            if (string.len == 0 and all.len != 1) {
                fr.lister.openItems(agents_tag, opener);
                fr.panel_frame.menu_bar.leave();
                return;
            }
            const name = if (string.len == 0) all[0].name else string;
            try openTab(fr, name, .none);
        },
        .continue_agent_session => try sessions.run(fr, string, opener, arena),
        .cancel_agent_turn => if (agentTab(fr, tab)) |t| if (fr.acp.connection(t.id)) |c| try c.cancel(),
        .restart_agent => if (agentTab(fr, tab)) |t| try fr.acp.start(fr, t.id, t.expr, .none),
        .set_agent_option => try options.run(fr, tab, string, opener),
        .attach_file_to_agent => try attach.file(fr, tab, string, opener),
        .attach_clipboard_image_to_agent => try attach.clipboardImage(fr, tab),
    }
}

/// Opens an Agent tab for the agent `name` with `session` taken up.
pub fn openTab(fr: *Frame, name: []const u8, session: Agents.Last) Allocator.Error!void {
    const panel = file_tabs.textPanel(fr);
    const t = try fr.tree.openTab(panel, Agents.view_name);
    try fr.tree.setTabExpr(t, name);
    fr.tree.focusPanel(panel);
    try fr.acp.start(fr, t.id, name, session);
}

/// The Agent tab `tab`, else the one that last had the focus.
pub fn agentTab(fr: *Frame, tab: u64) ?*ui.panels.Tab {
    if (fr.tree.tabFromId(tab)) |t| if (std.mem.eql(u8, t.view, Agents.view_name)) return t;
    const last = fr.tree.tabFromId(fr.acp.last_tab) orelse return null;
    return if (std.mem.eql(u8, last.view, Agents.view_name)) last else null;
}

pub fn status(fr: *Frame, kind: Kind, tab: u64) Status {
    return switch (kind) {
        .new_agent_session, .continue_agent_session => .{ .enabled = fr.acp.profiles.any() and fr.projects.current != null },
        .cancel_agent_turn => .{ .enabled = if (agentTab(fr, tab)) |t| if (fr.acp.connection(t.id)) |c| c.session.running and !c.session.canceling else false else false },
        .restart_agent => .{ .enabled = agentTab(fr, tab) != null },
        .set_agent_option => .{ .enabled = if (agentTab(fr, tab)) |t| if (fr.acp.connection(t.id)) |c| c.state == .ready and c.session.options.len != 0 else false else false },
        .attach_file_to_agent => .{ .enabled = agentTab(fr, tab) != null },
        .attach_clipboard_image_to_agent => .{ .enabled = fr.clipboard_has_image and if (agentTab(fr, tab)) |t| if (fr.acp.connection(t.id)) |c| c.agent.image else false else false },
    };
}

/// The agents as the lister's items.
pub fn items(fr: *Frame, arena: Allocator) Allocator.Error![]const ui.commands.Item {
    var out: std.ArrayList(ui.commands.Item) = .empty;
    for (try fr.acp.profiles.all(arena)) |p| try out.append(arena, .{ .name = p.name, .detail = p.command, .command = "new_agent_session", .string = p.name });
    return out.items;
}
