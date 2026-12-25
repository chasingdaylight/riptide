//! Attaching to an Agent tab's prompt (#535): Attach File to Agent, a file
//! of the project's from the lister, and Attach Clipboard Image to Agent,
//! which a paste into the prompt also does where the clipboard has an image
//! and no text.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const attachments = @import("attachments.zig");
const commands = @import("commands.zig");
const files = @import("files.zig");

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const path = std.Io.Dir.path;

/// The lister's tag for the project's files.
pub const files_tag = "acp_files";

/// Attaches the file `p`, or lists the files where it is empty.
pub fn file(fr: *Frame, tab: u64, p: []const u8, opener: ui.core.Key) Allocator.Error!void {
    const t = commands.agentTab(fr, tab) orelse return;
    fr.acp.last_tab = t.id;
    if (p.len == 0) {
        fr.lister.openItems(files_tag, opener);
        fr.panel_frame.menu_bar.leave();
        return;
    }
    const e = try fr.acp.entry(t.id);
    try e.attachments.add(p, null);
}

/// Attaches the clipboard's image, where the agent takes images.
pub fn clipboardImage(fr: *Frame, tab: u64) Allocator.Error!void {
    const t = commands.agentTab(fr, tab) orelse return;
    const c = fr.acp.connection(t.id) orelse return;
    if (!c.agent.image) return fr.setStatus("The agent takes no images.");
    const get = fr.clipboard_image orelse return;
    const png = try get(fr.acp.gpa) orelse return fr.setStatus("The clipboard has no image that can be read.");
    if (png.len > attachments.max_image) {
        fr.acp.gpa.free(png);
        return fr.setStatus("The clipboard's image is too large to send.");
    }
    const e = fr.acp.of(t.id) orelse return fr.acp.gpa.free(png);
    try e.attachments.addImage(png);
}

/// The project's files as the lister's items.
pub fn items(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const io = fr.io orelse return &.{};
    const p = try fr.projects.get(io);
    var out: std.ArrayList(Item) = .empty;
    for (try p.files(io)) |f| {
        const rel = if (files.within(p.root, f)) f[std.mem.trimEnd(u8, p.root, "\\/").len + 1 ..] else f;
        try out.append(arena, .{ .name = path.basename(rel), .detail = path.dirname(rel) orelse "", .command = "attach_file_to_agent", .string = f });
    }
    return out.items;
}

/// Reads a file for a prompt: its buffer's text where it is open.
pub fn reader(fr: *Frame) attachments.Reader {
    return .{ .ctx = fr, .func = readFile };
}

fn readFile(ctx: *anyopaque, arena: Allocator, p: []const u8) Allocator.Error!?[]const u8 {
    const fr: *Frame = @ptrCast(@alignCast(ctx));
    return files.read(fr, arena, p);
}

test {
    _ = @import("_test/attach.zig");
}
