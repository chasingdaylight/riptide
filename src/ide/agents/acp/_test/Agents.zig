//! Tests: an Agent tab in the window frame with the fake agent: New Agent
//! Session in the project's folder with RIPTIDE's MCP server; the view
//! built through a turn; an edit of a file open with changes not saved,
//! read from its buffer, asked about before it is written, and saved; a
//! read outside the folder refused; Cancel Agent Turn; the agent ended
//! with its tab.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Fake = @import("../../_test/fake_endpoint.zig");
const Connection = @import("../Connection.zig");
const Agents = @import("../Agents.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;
const Io = std.Io;
const StopReason = @import("rstd").acp.types.StopReason;
const Profiles = @import("../Profiles.zig");

/// Steps until `cond` holds of the agent, for five seconds at most.
fn until(f: *Fixture, comptime cond: fn (*Connection) bool) !*Connection {
    for (0..500) |_| {
        try f.step();
        if (f.frame.acp.tabs.items.len != 0) if (f.frame.acp.tabs.items[0].conn) |c| if (cond(c)) return c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn ready(c: *Connection) bool {
    return c.state == .ready and !c.session.running;
}

fn asking(c: *Connection) bool {
    return c.session.asked.items.len != 0;
}

/// Types `text` into the Agent view's prompt and sends it: a click starts
/// typing there.
fn typePrompt(f: *Fixture, a: Allocator, text: []const u8) !void {
    const p = try f.center(try a.print("###agent_prompt_{d}", .{f.frame.acp.tabs.items[0].tab}));
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    for (0..2) |_| try f.step();
    try f.typeText(text);
    try f.key(.@"return", 0);
    const c = f.frame.acp.tabs.items[0].conn orelse return error.NoAgent;
    for (c.session.messages.items) |m| if (m.role == .user and std.mem.startsWith(u8, m.text.items, text)) return;
    return error.NotSent;
}

fn lastText(c: *Connection) []const u8 {
    const m = c.session.messages.items;
    return if (m.len == 0) "" else m[m.len - 1].text.items;
}

test "ide agents acp: a session in an Agent tab, an edit asked about and saved, a read refused, a cancel" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "a.txt", .data = "on disk\n" });
    const root = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    const file = try Io.Dir.path.join(a, &.{ root, "a.txt" });
    const cwd = try std.process.currentPathAlloc(io, a);
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });

    var fake: Fake = .{ .gpa = testing.allocator };
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 900, .y = 700 };
    f.frame.io = io;
    f.frame.mcp.starter = .{ .ctx = &fake, .start = Fake.start };
    f.frame.mcp.exe = "C:\\R\\riptide.exe";
    const gpa = testing.allocator;
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.dupe(u8, exe) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();

    // the one agent known starts without a choice, in the project's folder
    try f.frame.queue.push("new_agent_session", .{});
    var c = try until(&f, ready);
    try testing.expectEqualStrings(root, c.cwd);
    try testing.expect(f.frame.agent_changes.started);
    try testing.expect(try c.prompt("servers"));
    c = try until(&f, ready);
    try testing.expect(std.mem.find(u8, lastText(c), "riptide: C:\\R\\riptide.exe mcp RIPTIDE_MCP_PIPE RIPTIDE_MCP_TOKEN RIPTIDE_PID") != null);

    // a turn of Markdown and a plan, typed into the view's prompt, and another after it
    try typePrompt(&f, a, "hello");
    c = try until(&f, ready);
    try typePrompt(&f, a, "servers");
    c = try until(&f, ready);
    try testing.expectEqual(3, c.session.plans.items[0].value.content.items.len);
    try f.step();

    // the file open with a change not saved: read from its buffer, asked about before the write
    try f.frame.openFile(file);
    const doc = for (0..500) |_| {
        try f.step();
        if (f.frame.documents.find(file)) |d| break d;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.NotOpen;
    const text_tab = f.frame.tree.focused.selected_tab orelse return error.NoTab;
    try testing.expectEqualStrings(file, text_tab.expr);
    try doc.buf.replace(.{ .min = 0, .max = doc.buf.len() }, "in the buffer\n");
    const tab = f.frame.acp.tabs.items[0].tab;
    try testing.expect(try c.prompt(try a.print("edit {s}", .{file})));
    c = try until(&f, asking);
    try testing.expectEqualStrings("Edit a.txt", c.session.tools.items[0].title);
    try testing.expect(f.frame.acp.asking());
    try c.choose("edit", "allow");
    for (0..500) |_| {
        try f.step();
        if (f.frame.acp.asked() != null) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try f.step();
    try f.popupKey(.@"return");
    c = try until(&f, ready);
    try testing.expectEqualStrings("Done: one line added.", lastText(c));
    const saved = try Io.Dir.cwd().readFileAlloc(io, file, a, .limited(1 << 20));
    try testing.expectEqualStrings("in the buffer\na line the fake agent added\n", saved);
    try testing.expect(!doc.buf.isModified());

    // Send Reference to Agent attaches the lines to the Agent tab's prompt, sent with their text (#539, #535)
    try doc.buf.setSelections(&.{.{ .cursor = 0, .mark = doc.buf.len() }}, 0);
    try f.frame.queue.push("send_reference_to_agent", .{ .tab = text_tab.id });
    try f.step();
    const entry = f.frame.acp.of(tab) orelse return error.NoAgent;
    try testing.expectEqual(1, entry.attachments.items.items.len);
    try testing.expectEqual(tab, (f.frame.tree.focused.selected_tab orelse return error.NoTab).id);
    // the view scrolls to its new rows first
    for (0..60) |_| try f.step();
    try typePrompt(&f, a, "look");
    c = try until(&f, ready);
    try testing.expectEqual(0, entry.attachments.items.items.len);
    try testing.expect(std.mem.startsWith(u8, lastText(c), "resource file:///"));
    try testing.expect(std.mem.endsWith(u8, lastText(c), "/a.txt#L1:2 in the buffer\na line the fake agent added\n\n"));

    // a read outside the folder, refused
    const outside = try Io.Dir.path.join(a, &.{ cwd, "build.zig" });
    try testing.expect(try c.prompt(try a.print("read {s}", .{outside})));
    for (0..500) |_| {
        try f.step();
        if (f.frame.acp.asked() != null) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try f.step();
    try f.popupKey(.esc);
    c = try until(&f, ready);
    try testing.expect(std.mem.endsWith(u8, lastText(c), "(could not read)"));

    // Cancel Agent Turn on the tab that last had the focus
    try testing.expect(try c.prompt("wait"));
    c = try until(&f, asking);
    try f.frame.queue.push("cancel_agent_turn", .{ .tab = tab });
    c = try until(&f, ready);
    try testing.expectEqual(@as(?StopReason, .cancelled), c.session.last_stop);

    // the agent ends with its tab
    const t = f.frame.tree.tabFromId(tab) orelse return error.NoTab;
    try testing.expectEqualStrings(Agents.view_name, t.view);
    f.frame.tree.closeTab(t);
    try f.step();
    try testing.expectEqual(0, f.frame.acp.tabs.items.len);
}

test "ide agents acp: the user's agents read and written, found ones replaced by name" {
    var p: Profiles = .init(testing.allocator);
    defer p.deinit();
    try testing.expect(!p.allow_commands);
    try p.read("agents_run_commands: 1\nagent_client: {name: \"opencode (ACP)\", command: \"opencode acp --log\"}\nagent_client: {name: Mine, command: \"mine --acp\"}\n");
    try testing.expectEqual(2, p.own.items.len);
    const found = [_]Profiles.Profile{ .{ .name = "opencode (ACP)", .command = "C:\\bin\\opencode.exe acp" }, .{ .name = "Claude Code (ACP)", .command = "claude-agent-acp.cmd" } };
    p.found = &found;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const all = try p.all(arena_state.allocator());
    try testing.expectEqual(3, all.len);
    try testing.expectEqualStrings("Claude Code (ACP)", all[0].name);
    try testing.expectEqualStrings("opencode acp --log", (p.find("opencode (ACP)") orelse return error.NotFound).command);
    const text = try p.write(testing.allocator);
    defer testing.allocator.free(text);
    var again: Profiles = .init(testing.allocator);
    defer again.deinit();
    try again.read(text);
    try testing.expectEqual(2, again.own.items.len);
    try testing.expect(again.allow_commands);
    try testing.expectEqualStrings("mine --acp", again.own.items[1].command);
}
