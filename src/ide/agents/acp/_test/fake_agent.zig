//! An agent of the Agent Client Protocol for the tests and the window's
//! checks, built by `zig build test` as `fake-acp`: it starts (version 2
//! with `--version-2`; wanting a login first with `--login`, or with
//! `--login-terminal` one in a terminal, which `--do-login` makes; offering `session/resume` in place
//! of `session/load` with `--resume`, and neither with `--forgetful`; listing its sessions with `--sessions`), makes a
//! session, and for each prompt does what its first word says:
//! `edit PATH` reads the file through the client, asks to add a line to it
//! with the change as a diff, and writes it through the client if
//! allowed; `both PATH` adds one at the file's start too, two hunks, and
//! told of the hunks kept it makes the edit of the end alone; `read PATH` says the file's first line; `wait` asks about a
//! command and waits until canceled; `run COMMAND ARGS...` runs the
//! command in a terminal of the client's, waits for it, says how it ended
//! and its output, and releases it, `shell LINE` does so with a whole line
//! as the command, and `kill COMMAND ARGS...` kills it first; `servers`
//! says the MCP servers it was given; `/status` gives the session a title, its usage, a notice
//! and a plan in Markdown, and `/forget` removes that plan (both are its
//! slash commands); `mode` changes its mode by itself; `markdown` says one of everything Markdown has; a
//! prompt with blocks other than text is answered with a line for each of
//! those (its type, name and URI, and the text of an embedded file or the
//! type of an image); anything else with a message in
//! Markdown, a thought and a plan. Its session has three options (a mode, a
//! model, of which one is refused, and a boolean), or with `--modes` modes
//! only. It logs to its standard error.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Value = std.json.Value;
const jsonrpc = rstd.lsp.jsonrpc;
const types = rstd.acp.types;

const added = "a line the fake agent added\n";

/// What `markdown` says, with all the Agent view draws.
const markdown =
    \\# A heading
    \\
    \\A paragraph long enough to be broken at its words, with **strong**, *emphasis*,
    \\***both***, ~~struck out~~, `inline code` and [a link](https://ziglang.org), which goes on
    \\until it is wider than the view that shows it.
    \\
    \\## Lists
    \\
    \\1. first
    \\2. second, with a list:
    \\   - inner *one*
    \\   - [x] done
    \\
    \\> A quote, `quoted`.
    \\
    \\```zig
    \\pub fn main() void {
    \\    return; // the end
    \\}
    \\```
    \\
    \\```python
    \\print("no grammar")
    \\```
    \\
    \\| Name | Value |
    \\| --- | --- |
    \\| one | 1 |
    \\| second | 22 |
    \\
    \\---
    \\
    \\The end, 1 &lt; 2.
;

/// A select's choice and an option, as the protocol writes them.
const Choice = struct { value: []const u8, name: []const u8, description: ?[]const u8 = null };
const ConfigOptions = struct {
    struct { id: []const u8, name: []const u8, category: []const u8, type: []const u8, currentValue: []const u8, options: struct { Choice, Choice } },
    struct { id: []const u8, name: []const u8, category: []const u8, type: []const u8, currentValue: []const u8, options: struct {
        struct { group: []const u8, name: []const u8, options: struct { Choice, Choice } },
        struct { group: []const u8, name: []const u8, options: struct { Choice } },
    } },
    struct { id: []const u8, name: []const u8, description: []const u8, type: []const u8, currentValue: bool },
};

const AuthMethod = struct {
    id: []const u8,
    name: []const u8,
    description: []const u8,
    type: ?[]const u8 = null,
    args: ?[]const []const u8 = null,
    env: ?struct { FAKE_LOGIN: []const u8 } = null,
};

/// What a login in a terminal leaves in the folder.
const login_file = "fake-login.txt";

const Agent = struct {
    gpa: Allocator,
    io: Io,
    out: Io.File,
    version: i64 = 1,
    logged_in: bool = true,
    login_terminal: bool = false,
    /// The prompt being answered.
    turn: ?jsonrpc.Id = null,
    next: i64 = 0,
    /// What the turn waits for, by the request's ID.
    waiting: enum { none, read_for_edit, read, permission_edit, permission_wait, write, term_create, term_kill, term_wait, term_output, term_release } = .none,
    waiting_id: i64 = 0,
    path: []u8 = "",
    old: []u8 = "",
    /// Whether the edit adds a line at the file's start too.
    both: bool = false,
    servers: []u8 = "",
    /// The terminal of `run` and `kill`, and whether it is killed first.
    term: []u8 = "",
    kill_first: bool = false,
    exit_text: []u8 = "",
    /// Its options now, and whether it gives modes only.
    modes_only: bool = false,
    /// Whether it loads a session, replaying it, and whether it resumes one.
    loads: bool = true,
    resumes: bool = false,
    /// Whether it lists its sessions, two pages of them.
    lists: bool = false,
    coding: bool = false,
    large: bool = false,
    web: bool = false,

    fn modeName(self: *const Agent) []const u8 {
        return if (self.coding) "code" else "ask";
    }

    /// The options as they are now.
    fn configOptions(self: *const Agent) ConfigOptions {
        return .{
            .{ .id = "mode", .name = "Mode", .category = "mode", .type = "select", .currentValue = self.modeName(), .options = .{
                .{ .value = "ask", .name = "Ask", .description = "Asks before each change." },
                .{ .value = "code", .name = "Code", .description = "Makes changes." },
            } },
            .{ .id = "model", .name = "Model", .category = "model", .type = "select", .currentValue = if (self.large) "large" else "small", .options = .{
                .{ .group = "now", .name = "Now", .options = .{ .{ .value = "small", .name = "Small" }, .{ .value = "large", .name = "Large" } } },
                .{ .group = "old", .name = "Old", .options = .{.{ .value = "gone", .name = "Gone" }} },
            } },
            .{ .id = "web", .name = "Web Search", .description = "Lets the agent search.", .type = "boolean", .currentValue = self.web },
        };
    }

    /// Sets an option by `params`; false for a value refused.
    fn setOption(self: *Agent, params: ?Value) bool {
        const id = types.optString(params, "configId") orelse return false;
        if (std.mem.eql(u8, id, "web")) {
            self.web = switch (types.get(params, "value") orelse return false) {
                .bool => |b| b,
                else => return false,
            };
            return true;
        }
        const value = types.optString(params, "value") orelse return false;
        if (std.mem.eql(u8, value, "gone")) return false;
        if (std.mem.eql(u8, id, "mode")) self.coding = std.mem.eql(u8, value, "code");
        if (std.mem.eql(u8, id, "model")) self.large = std.mem.eql(u8, value, "large");
        return true;
    }

    fn send(self: *Agent, body: []u8) !void {
        defer self.gpa.free(body);
        const framed = try std.mem.concat(self.gpa, u8, &.{ body, "\n" });
        defer self.gpa.free(framed);
        try self.out.writeStreamingAll(self.io, framed);
    }

    fn update(self: *Agent, u: anytype) !void {
        try self.send(try jsonrpc.notification(self.gpa, "session/update", .{ .sessionId = "fake-session", .update = u }));
    }

    fn say(self: *Agent, text: []const u8) !void {
        try self.update(.{ .sessionUpdate = "agent_message_chunk", .content = .{ .type = "text", .text = text } });
    }

    fn ask(self: *Agent, what: @TypeOf(self.waiting), method: []const u8, params: anytype) !void {
        self.next += 1;
        self.waiting = what;
        self.waiting_id = self.next;
        try self.send(try jsonrpc.request(self.gpa, .{ .number = self.next }, method, params));
    }

    fn end(self: *Agent, reason: []const u8) !void {
        const id = self.turn orelse return;
        self.turn = null;
        self.waiting = .none;
        try self.send(try jsonrpc.response(self.gpa, id, .{ .stopReason = reason }));
    }

    fn setPath(self: *Agent, p: []const u8) !void {
        self.gpa.free(self.path);
        self.path = try self.gpa.dupe(u8, p);
    }

    fn handle(self: *Agent, body: []const u8) !void {
        var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const msg = jsonrpc.parse(arena, body) catch return;
        switch (msg) {
            .request => |r| try self.request(arena, r.id, r.method, r.params),
            .notification => |n| if (std.mem.eql(u8, n.method, "session/cancel")) try self.end("cancelled"),
            .response => |r| try self.answered(arena, r.id, r.result),
        }
    }

    fn request(self: *Agent, arena: Allocator, id: jsonrpc.Id, method: []const u8, params: ?Value) !void {
        if (std.mem.eql(u8, method, "initialize")) {
            std.debug.print("fake agent: initialize\n", .{});
            const in_terminal = self.login_terminal and types.get(types.get(types.get(params, "clientCapabilities"), "auth"), "terminal") != null;
            const methods: [1]AuthMethod = .{if (in_terminal)
                .{ .id = "fake-terminal", .name = "Log In", .description = "Asks in a terminal.", .type = "terminal", .args = &.{"--do-login"}, .env = .{ .FAKE_LOGIN = "1" } }
            else
                .{ .id = "fake-login", .name = "Log In", .description = "Logs the fake agent in." }};
            return self.send(try jsonrpc.response(self.gpa, id, .{
                .protocolVersion = self.version,
                .agentCapabilities = .{ .loadSession = self.loads, .sessionCapabilities = .{ .@"resume" = if (self.resumes) @as(?@TypeOf(jsonrpc.empty), jsonrpc.empty) else null, .list = if (self.lists) @as(?@TypeOf(jsonrpc.empty), jsonrpc.empty) else null }, .promptCapabilities = .{ .embeddedContext = true, .image = true } },
                .agentInfo = .{ .name = "fake-acp", .title = "Fake Agent", .version = "1.0.0" },
                .authMethods = methods,
            }));
        }
        if (std.mem.eql(u8, method, "authenticate")) {
            self.logged_in = true;
            return self.send(try jsonrpc.response(self.gpa, id, jsonrpc.empty));
        }
        if (std.mem.eql(u8, method, "session/new")) {
            if (!self.logged_in) return self.send(try jsonrpc.errorResponse(self.gpa, id, -32000, "Authentication required"));
            var list: std.ArrayList(u8) = .empty;
            if (types.get(params, "mcpServers")) |s| for (s.array.items) |srv| {
                try list.print(arena, "{s}: {s} {s}", .{ types.optString(srv, "name") orelse "", types.optString(srv, "command") orelse "", if (types.get(srv, "args")) |a| a.array.items[0].string else "" });
                if (types.get(srv, "env")) |env| for (env.array.items) |e| try list.print(arena, " {s}", .{types.optString(e, "name") orelse ""});
                try list.append(arena, '\n');
            };
            self.gpa.free(self.servers);
            self.servers = try self.gpa.dupe(u8, list.items);
            if (self.modes_only) return self.send(try jsonrpc.response(self.gpa, id, .{ .sessionId = "fake-session", .modes = .{ .currentModeId = self.modeName(), .availableModes = .{ .{ .id = "ask", .name = "Ask" }, .{ .id = "code", .name = "Code" } } } }));
            try self.send(try jsonrpc.response(self.gpa, id, .{ .sessionId = "fake-session", .configOptions = self.configOptions() }));
            return self.update(.{ .sessionUpdate = "available_commands_update", .availableCommands = .{
                .{ .name = "status", .description = "Says how the session stands.", .input = null },
                .{ .name = "forget", .description = "Forgets a plan.", .input = .{ .hint = "the plan's name" } },
            } });
        }
        if (self.lists and std.mem.eql(u8, method, "session/list")) {
            if (!self.logged_in) return self.send(try jsonrpc.errorResponse(self.gpa, id, -32000, "Authentication required"));
            const cwd = types.optString(params, "cwd") orelse "";
            if (types.optString(params, "cursor") == null) return self.send(try jsonrpc.response(self.gpa, id, .{ .nextCursor = "page 2", .sessions = .{
                .{ .sessionId = "fake-session", .cwd = cwd, .title = "Old work", .updatedAt = "2026-03-01T10:00:00Z" },
                .{ .sessionId = "elsewhere", .cwd = "C:\\elsewhere", .title = "Other work", .updatedAt = "2026-05-01T10:00:00Z" },
            } }));
            return self.send(try jsonrpc.response(self.gpa, id, .{ .sessions = .{
                .{ .sessionId = "untitled", .cwd = cwd },
                .{ .sessionId = "gone", .cwd = cwd, .title = "Newer\nwork", .updatedAt = "2026-04-01T10:00:00+02:00" },
            } }));
        }
        const load = std.mem.eql(u8, method, "session/load");
        if (load or std.mem.eql(u8, method, "session/resume")) {
            if (!self.logged_in) return self.send(try jsonrpc.errorResponse(self.gpa, id, -32000, "Authentication required"));
            if (load) try self.update(.{ .sessionUpdate = "user_message_chunk", .content = .{ .type = "text", .text = "What did we do?" } });
            if (!std.mem.eql(u8, types.optString(params, "sessionId") orelse "", "fake-session")) return self.send(try jsonrpc.errorResponse(self.gpa, id, -32002, "Unknown session"));
            if (load) try self.say("We looked at `a.txt`.");
            return self.send(try jsonrpc.response(self.gpa, id, .{ .configOptions = self.configOptions() }));
        }
        if (std.mem.eql(u8, method, "session/set_config_option")) {
            if (!self.setOption(params)) return self.send(try jsonrpc.errorResponse(self.gpa, id, -32602, "That model is not offered any more."));
            return self.send(try jsonrpc.response(self.gpa, id, .{ .configOptions = self.configOptions() }));
        }
        if (std.mem.eql(u8, method, "session/set_mode")) {
            self.coding = std.mem.eql(u8, types.optString(params, "modeId") orelse "", "code");
            return self.send(try jsonrpc.response(self.gpa, id, jsonrpc.empty));
        }
        if (!std.mem.eql(u8, method, "session/prompt")) return self.send(try jsonrpc.errorResponse(self.gpa, id, jsonrpc.method_not_found, "Method not found"));
        // RIPTIDE numbers its requests
        if (id != .number) return error.StringId;
        self.turn = id;
        const blocks = types.get(params, "prompt") orelse return self.end("refusal");
        const said = if (blocks.array.items.len != 0) types.optString(blocks.array.items[0], "text") orelse "" else "";
        var others: std.ArrayList(u8) = .empty;
        for (blocks.array.items) |b| {
            const kind = types.optString(b, "type") orelse "";
            if (std.mem.eql(u8, kind, "text")) continue;
            if (types.get(b, "resource")) |r| {
                try others.print(arena, "resource {s} {s}\n", .{ types.optString(r, "uri") orelse "", types.optString(r, "text") orelse "" });
                continue;
            }
            if (types.optString(b, "data")) |data| {
                try others.print(arena, "image {s} {s} {d}\n", .{ types.optString(b, "mimeType") orelse "", types.optString(b, "uri") orelse "-", data.len });
                continue;
            }
            try others.print(arena, "{s} {s} {s}\n", .{ kind, types.optString(b, "name") orelse "", types.optString(b, "uri") orelse "" });
        }
        if (others.items.len != 0) {
            try self.say(others.items);
            return self.end("end_turn");
        }
        var words = std.mem.tokenizeScalar(u8, said, ' ');
        const first = words.next() orelse "";
        var rest = std.mem.trim(u8, said[@min(said.len, first.len)..], " ");
        const told = std.mem.startsWith(u8, said, "I accepted only part");
        if (told or std.mem.eql(u8, first, "edit") or std.mem.eql(u8, first, "both")) {
            self.both = std.mem.eql(u8, first, "both");
            if (told) rest = keptFile(said);
            try self.setPath(rest);
            try self.update(.{ .sessionUpdate = "tool_call", .toolCallId = "edit", .title = try arena.print("Edit {s}", .{std.Io.Dir.path.basename(rest)}), .kind = "edit", .status = "pending", .locations = .{.{ .path = rest, .line = 1 }} });
            return self.ask(.read_for_edit, "fs/read_text_file", .{ .sessionId = "fake-session", .path = rest });
        }
        if (std.mem.eql(u8, first, "read")) {
            try self.setPath(rest);
            return self.ask(.read, "fs/read_text_file", .{ .sessionId = "fake-session", .path = rest, .line = 1, .limit = 1 });
        }
        if (std.mem.eql(u8, first, "wait")) {
            try self.update(.{ .sessionUpdate = "tool_call", .toolCallId = "run", .title = "Run `zig build test`", .kind = "execute", .status = "in_progress" });
            return self.ask(.permission_wait, "session/request_permission", .{ .sessionId = "fake-session", .toolCall = .{ .toolCallId = "run" }, .options = .{
                .{ .optionId = "allow", .name = "Allow", .kind = "allow_once" },
                .{ .optionId = "always", .name = "Always Allow", .kind = "allow_always" },
                .{ .optionId = "reject", .name = "Reject", .kind = "reject_once" },
            } });
        }
        if (std.mem.eql(u8, first, "shell")) {
            self.kill_first = false;
            return self.ask(.term_create, "terminal/create", .{ .sessionId = "fake-session", .command = rest });
        }
        if (std.mem.eql(u8, first, "run") or std.mem.eql(u8, first, "kill")) {
            self.kill_first = std.mem.eql(u8, first, "kill");
            const program = words.next() orelse return self.end("refusal");
            var args: std.ArrayList([]const u8) = .empty;
            while (words.next()) |w| try args.append(arena, w);
            return self.ask(.term_create, "terminal/create", .{ .sessionId = "fake-session", .command = program, .args = args.items, .env = .{.{ .name = "FAKE_AGENT", .value = "1" }}, .outputByteLimit = 4096 });
        }
        if (std.mem.eql(u8, first, "mode")) {
            self.coding = !self.coding;
            if (self.modes_only) try self.update(.{ .sessionUpdate = "current_mode_update", .currentModeId = self.modeName() }) else try self.update(.{ .sessionUpdate = "config_option_update", .configOptions = self.configOptions() });
            return self.end("end_turn");
        }
        if (std.mem.eql(u8, first, "/status")) {
            try self.update(.{ .sessionUpdate = "session_info_update", .title = "Status asked" });
            try self.update(.{ .sessionUpdate = "usage_update", .used = 53000, .size = 200000, .cost = .{ .amount = 0.25, .currency = "USD" } });
            try self.update(.{ .sessionUpdate = "notice", .severity = "warning", .title = "Nearly full", .description = "The context is a quarter used." });
            try self.update(.{ .sessionUpdate = "plan_update", .plan = .{ .type = "markdown", .planId = "notes", .content = "Notes:\n\n- read `a.txt`\n- write it again", .path = "C:\\plans\\notes.md" } });
            return self.end("end_turn");
        }
        if (std.mem.eql(u8, first, "/forget")) {
            try self.update(.{ .sessionUpdate = "plan_removed", .planId = "notes" });
            try self.update(.{ .sessionUpdate = "session_info_update", .title = null });
            return self.end("end_turn");
        }
        if (std.mem.eql(u8, first, "markdown")) {
            try self.say(markdown);
            return self.end("end_turn");
        }
        if (std.mem.eql(u8, first, "servers")) {
            try self.say(self.servers);
            return self.end("end_turn");
        }
        try self.update(.{ .sessionUpdate = "agent_thought_chunk", .content = .{ .type = "text", .text = "The user said hello; answer with a plan." } });
        try self.say("# Hello\n\nI am the **fake agent**. Here is some code:\n\n```zig\nconst x = 1;\n```\n\n");
        try self.say("- one\n- two\n");
        try self.update(.{ .sessionUpdate = "plan", .entries = .{
            .{ .content = "Read the project", .priority = "high", .status = "completed" },
            .{ .content = "Make the change", .priority = "medium", .status = "in_progress" },
            .{ .content = "Run the tests", .priority = "low", .status = "pending" },
        } });
        try self.end("end_turn");
    }

    /// The file named before the first diff in what it was told.
    fn keptFile(said: []const u8) []const u8 {
        const stop = std.mem.find(u8, said, "\n```diff") orelse return "";
        const start = std.mem.findScalarLast(u8, said[0..stop], '\n') orelse return "";
        return said[start + 1 .. stop];
    }

    fn answered(self: *Agent, arena: Allocator, id: ?jsonrpc.Id, result: ?Value) !void {
        const n = if (id) |i| switch (i) {
            .number => |x| x,
            .string => return,
        } else return;
        if (n != self.waiting_id) return;
        const what = self.waiting;
        self.waiting = .none;
        switch (what) {
            .none => {},
            .read_for_edit => {
                const old = types.optString(result, "content") orelse "";
                self.gpa.free(self.old);
                self.old = try self.gpa.dupe(u8, old);
                const new = try std.mem.concat(arena, u8, &.{ if (self.both) added else "", old, added });
                try self.update(.{ .sessionUpdate = "tool_call_update", .toolCallId = "edit", .content = .{.{ .type = "diff", .path = self.path, .oldText = old, .newText = new }} });
                try self.ask(.permission_edit, "session/request_permission", .{ .sessionId = "fake-session", .toolCall = .{ .toolCallId = "edit" }, .options = .{
                    .{ .optionId = "allow", .name = "Allow", .kind = "allow_once" },
                    .{ .optionId = "reject", .name = "Reject", .kind = "reject_once" },
                } });
            },
            .read => {
                const text = types.optString(result, "content") orelse "(could not read)";
                try self.say(try arena.print("The first line of `{s}` is: {s}", .{ std.Io.Dir.path.basename(self.path), std.mem.trimEnd(u8, text, "\r\n") }));
                try self.end("end_turn");
            },
            .permission_edit, .permission_wait => {
                const outcome = types.get(result, "outcome");
                if (std.mem.eql(u8, types.optString(outcome, "outcome") orelse "", "cancelled")) return;
                const allowed = std.mem.startsWith(u8, types.optString(outcome, "optionId") orelse "", "allow") or std.mem.eql(u8, types.optString(outcome, "optionId") orelse "", "always");
                const tool = if (what == .permission_edit) "edit" else "run";
                if (!allowed) {
                    try self.update(.{ .sessionUpdate = "tool_call_update", .toolCallId = tool, .status = "failed" });
                    try self.say("The change was rejected.");
                    return self.end("end_turn");
                }
                if (what == .permission_wait) {
                    try self.update(.{ .sessionUpdate = "tool_call_update", .toolCallId = tool, .status = "completed", .content = .{.{ .type = "content", .content = .{ .type = "text", .text = "All 12 tests passed." } }} });
                    return self.end("end_turn");
                }
                try self.update(.{ .sessionUpdate = "tool_call_update", .toolCallId = tool, .status = "in_progress" });
                try self.ask(.write, "fs/write_text_file", .{ .sessionId = "fake-session", .path = self.path, .content = try std.mem.concat(arena, u8, &.{ if (self.both) added else "", self.old, added }) });
            },
            .term_create => {
                const term = types.optString(result, "terminalId") orelse {
                    try self.say("The command was refused.");
                    return self.end("end_turn");
                };
                self.gpa.free(self.term);
                self.term = try self.gpa.dupe(u8, term);
                try self.update(.{ .sessionUpdate = "tool_call", .toolCallId = "term", .title = "Run a command", .kind = "execute", .status = "in_progress", .content = .{.{ .type = "terminal", .terminalId = term }} });
                if (self.kill_first) return self.ask(.term_kill, "terminal/kill", .{ .sessionId = "fake-session", .terminalId = term });
                try self.ask(.term_wait, "terminal/wait_for_exit", .{ .sessionId = "fake-session", .terminalId = term });
            },
            .term_kill => try self.ask(.term_wait, "terminal/wait_for_exit", .{ .sessionId = "fake-session", .terminalId = self.term }),
            .term_wait => {
                self.gpa.free(self.exit_text);
                self.exit_text = if (types.get(result, "exitCode")) |c| try self.gpa.dupe(u8, try arena.print("{d}", .{c.integer})) else try self.gpa.dupe(u8, "none");
                try self.ask(.term_output, "terminal/output", .{ .sessionId = "fake-session", .terminalId = self.term });
            },
            .term_output => {
                try self.say(try arena.print("exit {s}: {s}", .{ self.exit_text, types.optString(result, "output") orelse "(no output)" }));
                try self.ask(.term_release, "terminal/release", .{ .sessionId = "fake-session", .terminalId = self.term });
            },
            .term_release => {
                try self.update(.{ .sessionUpdate = "tool_call_update", .toolCallId = "term", .status = "completed" });
                try self.end("end_turn");
            },
            .write => {
                const failed = result == null;
                try self.update(.{ .sessionUpdate = "tool_call_update", .toolCallId = "edit", .status = if (failed) "failed" else "completed" });
                try self.say(if (failed) "The file could not be written." else "Done: one line added.");
                try self.end("end_turn");
            },
        }
    }
};

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
    const io = init.io;
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    var agent: Agent = .{ .gpa = gpa, .io = io, .out = Io.File.stdout() };
    defer {
        gpa.free(agent.path);
        gpa.free(agent.old);
        gpa.free(agent.servers);
        gpa.free(agent.term);
        gpa.free(agent.exit_text);
    }
    for (argv[1..]) |a| {
        if (std.mem.eql(u8, a, "--version-2")) agent.version = 2;
        if (std.mem.eql(u8, a, "--login")) agent.logged_in = false;
        if (std.mem.eql(u8, a, "--login-terminal")) {
            agent.login_terminal = true;
            agent.logged_in = if (Io.Dir.cwd().access(io, login_file, .{})) true else |_| false;
        }
        if (std.mem.eql(u8, a, "--do-login")) {
            try Io.Dir.cwd().writeFile(io, .{ .sub_path = login_file, .data = "" });
            try agent.out.writeStreamingAll(io, "The fake agent is logged in.\r\n");
            return 0;
        }
        if (std.mem.eql(u8, a, "--modes")) agent.modes_only = true;
        if (std.mem.eql(u8, a, "--resume") or std.mem.eql(u8, a, "--forgetful")) agent.loads = false;
        if (std.mem.eql(u8, a, "--sessions")) agent.lists = true;
        if (std.mem.eql(u8, a, "--resume")) agent.resumes = true;
    }
    std.debug.print("fake agent: started\n", .{});
    var lines: rstd.acp.Lines = .{};
    defer lines.deinit(gpa);
    var buf: [4096]u8 = undefined;
    const in = Io.File.stdin();
    while (true) {
        const n = in.readStreaming(io, &.{&buf}) catch return 1;
        if (n == 0) return 0;
        try lines.feed(gpa, buf[0..n]);
        while (lines.next()) |line| try agent.handle(line);
    }
}
