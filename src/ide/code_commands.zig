//! The commands that ask the language server about the code at the cursor
//! of a text tab, going from a form to an event's handler, starting the
//! servers again, going back and forward among the places gone to, and the
//! Code menu; bound as Visual Studio binds them (Ctrl+Space,
//! Ctrl+Shift+Space, F12, Ctrl+F12, Shift+F12, F2, Ctrl+T, Ctrl+.), and
//! going back and forward as the RAD Debugger does (Alt+Left, Alt+Right).

const std = @import("std");
const actions = @import("assist/actions.zig");
const ask = @import("assist/ask.zig");
const event_handlers = @import("event_handlers.zig");
const follow = @import("assist/follow.zig");
const format = @import("assist/format.zig");
const history = @import("history.zig");
const navigate = @import("assist/navigate.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Regs = ui.commands.Regs;
const Spec = ui.commands.Spec;

pub const Kind = enum { complete, signature_help, goto_definition, goto_declaration, find_references, rename_symbol, goto_symbol, go_back, go_forward, format_document, format_selection, code_actions, goto_event_handler, restart_language_servers };

pub const specs = [_]Spec{
    .{ .name = "complete", .display_name = "Complete Word", .description = "Lists what the language server would put at the cursor.", .search_tags = "completion,intellisense,suggest" },
    .{ .name = "signature_help", .display_name = "Parameter Info", .description = "Shows the parameters of the call the cursor is in.", .search_tags = "signature,call,intellisense" },
    .{ .name = "goto_definition", .display_name = "Go To Definition", .description = "Goes to where the name at the cursor is defined.", .search_tags = "definition,navigate,jump" },
    .{ .name = "goto_declaration", .display_name = "Go To Declaration", .description = "Goes to where the name at the cursor is declared.", .search_tags = "declaration,navigate,jump" },
    .{ .name = "find_references", .display_name = "Find All References", .description = "Lists the places that use the name at the cursor.", .search_tags = "references,usages,navigate" },
    .{ .name = "rename_symbol", .display_name = "Rename", .description = "Renames the name at the cursor wherever it is used.", .search_tags = "rename,refactor" },
    .{ .name = "goto_symbol", .display_name = "Go To Symbol", .description = "Lists the project's symbols whose names match what is typed.", .search_tags = "symbol,workspace,navigate" },
    .{ .name = "go_back", .display_name = "Go Back", .icon = .left_arrow, .description = "Returns to the place gone from before, in the history of places gone to.", .search_tags = "back,history,navigate" },
    .{ .name = "go_forward", .display_name = "Go Forward", .icon = .right_arrow, .description = "Returns to the next place in the history of places gone to.", .search_tags = "forward,history,navigate" },
    .{ .name = "format_document", .display_name = "Format Document", .description = "Formats the file through its language server.", .search_tags = "format,fmt,indent,beautify" },
    .{ .name = "format_selection", .display_name = "Format Selection", .description = "Formats the selected lines through the file's language server.", .search_tags = "format,fmt,indent,beautify" },
    .{ .name = "code_actions", .display_name = "Code Actions", .description = "Lists the language server's fixes and refactorings for the selection and the problems on its lines.", .search_tags = "quick fix,fix,refactor,lightbulb,code action" },
    .{ .name = "goto_event_handler", .display_name = "Go To Event Handler", .description = "Opens the handler of the selected control's first event, or of the form's load, writing it when there is none.", .search_tags = "event,handler,designer,code" },
    .{ .name = "restart_language_servers", .display_name = "Restart Language Servers", .description = "Stops the language servers; each starts again with a file of its language open.", .search_tags = "lsp,server,restart" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The Code menu's commands, and their letters.
pub const menu = [_][]const u8{ "complete", "signature_help", "goto_definition", "goto_declaration", "find_references", "rename_symbol", "goto_symbol", "go_back", "go_forward", "format_document", "format_selection", "code_actions", "goto_event_handler", "restart_language_servers", "", "send_reference_to_agent" };
pub const menu_codepoints = [_]u21{ 'w', 'p', 'd', 'e', 'r', 'n', 's', 'b', 'f', 'o', 'c', 'a', 'h', 'l', 0, 0 };

comptime {
    std.debug.assert(menu.len == menu_codepoints.len);
}

/// Runs `kind` with `regs`, in the text tab they name.
pub fn run(fr: *Frame, kind: Kind, regs: Regs, arena: Allocator) Allocator.Error!void {
    if (kind == .goto_symbol) {
        fr.lister.openItems(navigate.symbols_tag, regs.ui_key);
        return fr.panel_frame.menu_bar.leave();
    }
    if (kind == .go_back or kind == .go_forward) return history.step(fr, kind == .go_back, arena);
    if (kind == .goto_event_handler) {
        const d = fr.commandDesign(regs.tab) orelse fr.targetDesign() orelse return fr.setStatus("No form is open in the designer");
        return event_handlers.go(fr, d, arena);
    }
    if (kind == .restart_language_servers) {
        try fr.servers.restart();
        return fr.setStatus("Language servers stopped; each starts again with a file of its language open");
    }
    const t = fr.textTab(regs.tab) orelse return;
    const doc = fr.documents.find(t.expr) orelse return;
    if (ask.serverOf(fr, doc) == null) return fr.setStatus("No language server runs for this file");
    const as = &fr.assist;
    if (as.tab != t.id) {
        try as.closeAll(fr);
        as.tab = t.id;
    }
    switch (kind) {
        .complete => {
            as.dismissed = std.math.maxInt(u64);
            try follow.askCompletion(fr, arena, doc, follow.wordStart(&doc.buf, doc.buf.primarySelection().cursor));
        },
        .signature_help => try follow.askCall(fr, arena, doc),
        .format_document, .format_selection => _ = try format.begin(fr, arena, doc, t, kind == .format_selection, false),
        .code_actions => try actions.begin(fr, arena, doc),
        .goto_definition => try navigate.begin(fr, arena, doc, .definition, ""),
        .goto_declaration => try navigate.begin(fr, arena, doc, .declaration, ""),
        .find_references => try navigate.begin(fr, arena, doc, .references, ""),
        // the name typed, or the query's row to type it in, with the word at the cursor
        .rename_symbol => if (regs.string.len != 0) try navigate.begin(fr, arena, doc, .rename, regs.string) else {
            const st = try fr.panel_frame.states.get(text_view.TabState, t.id);
            const cursor = doc.buf.primarySelection().cursor;
            const word = try doc.buf.slice(arena, .{ .min = follow.wordStart(&doc.buf, cursor), .max = follow.wordEnd(&doc.buf, cursor) });
            st.query.begin(.rename, word);
        },
        // run above, without a text tab
        .goto_symbol, .go_back, .go_forward, .goto_event_handler, .restart_language_servers => {},
    }
}
