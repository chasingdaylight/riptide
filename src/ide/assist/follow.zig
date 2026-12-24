//! What the editing of the focused text tab asks of its language server:
//! the completion list as a word is begun or a trigger character typed,
//! asked again as the word goes on where the list was incomplete, and
//! closed as the cursor leaves the word; the call helper at a call's
//! trigger characters, and again as the call is edited; hover once the
//! mouse rests on a word; and the commands that ask for the first two.

const std = @import("std");
const ask = @import("ask.zig");
const problems = @import("../problems.zig");
const ui = @import("../../ui/__root__.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");
const Assist = @import("Assist.zig");

const Allocator = std.mem.Allocator;
const Buffer = @import("rstd").text.Buffer;
const editor = ui.editor;

/// What the editor's build is compared with: the text's length and the
/// cursor before it.
pub const Before = struct { len: u64, cursor: u64 };

pub fn before(buf: *const Buffer) Before {
    return .{ .len = buf.len(), .cursor = buf.primarySelection().cursor };
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c >= 0x80;
}

/// Where the word that ends at `off` starts.
pub fn wordStart(buf: *const Buffer, off: u64) u64 {
    var a = off;
    while (a > 0 and isWord(buf.byteAt(a - 1))) a -= 1;
    return a;
}

/// Where the word that starts at `off` ends.
pub fn wordEnd(buf: *const Buffer, off: u64) u64 {
    var b = off;
    while (b < buf.len() and isWord(buf.byteAt(b))) b += 1;
    return b;
}

/// The word around `off`, or the character there that is not a space;
/// null at a space or a line's end.
fn wordAround(buf: *const Buffer, off: u64) ?[2]u64 {
    if (off >= buf.len()) return null;
    const c = buf.byteAt(off);
    if (!isWord(c)) return if (std.ascii.isWhitespace(c)) null else .{ off, off + 1 };
    return .{ wordStart(buf, off), wordEnd(buf, off) };
}

fn isTrigger(c: u8, triggers: []const []const u8) bool {
    for (triggers) |t| if (t.len == 1 and t[0] == c) return true;
    return false;
}

/// Follows the editor's build `r` of `doc` in text tab `tab`, which has the
/// keyboard when `focused`; `b` is from before the build.
pub fn follow(fr: *Frame, s: *ui.core.State, tab: u64, doc: *Document, focused: bool, r: editor.Result, b: Before) Allocator.Error!void {
    const as = &fr.assist;
    if (!focused) {
        if (as.tab == tab) {
            try as.closeAll(fr);
            as.tab = 0;
        }
        return;
    }
    if (as.tab != tab) {
        try as.closeAll(fr);
        as.tab = tab;
    }
    as.cursor_anchor = r.cursor_anchor;
    as.built = true;
    const arena = s.buildArena();
    const buf = &doc.buf;
    const sel = buf.primarySelection();
    const single = buf.selections.items.len == 1 and sel.isEmpty();
    const cursor = sel.cursor;
    const typed = r.edited and single and buf.len() > b.len and cursor == b.cursor + (buf.len() - b.len);
    const ch: u8 = if (typed and cursor > 0) buf.byteAt(cursor - 1) else 0;

    // the completion list
    const c = &as.completion;
    if (!single) {
        try as.closeCompletion(fr);
    } else if (c.open or c.pending != null) {
        var word = c.start <= cursor;
        var i = c.start;
        while (word and i < cursor) : (i += 1) word = isWord(buf.byteAt(i));
        if (!word) {
            try as.closeCompletion(fr);
            if (typed and isTrigger(ch, try ask.characters(fr, arena, doc, "completionProvider", "triggerCharacters"))) try askCompletion(fr, arena, doc, cursor);
        } else if (typed and c.incomplete) try askCompletion(fr, arena, doc, c.start);
    } else if (typed) {
        const start = wordStart(buf, cursor);
        if (start != as.dismissed) as.dismissed = std.math.maxInt(u64);
        if (isWord(ch) and start != as.dismissed) {
            try askCompletion(fr, arena, doc, start);
        } else if (isTrigger(ch, try ask.characters(fr, arena, doc, "completionProvider", "triggerCharacters"))) try askCompletion(fr, arena, doc, cursor);
    }

    // the call helper
    const call_open = as.call.shown != null or as.call.pending != null;
    if (!single) {
        try as.closeCall(fr);
    } else if (typed and isTrigger(ch, try ask.characters(fr, arena, doc, "signatureHelpProvider", "triggerCharacters"))) {
        try askCall(fr, arena, doc);
    } else if (call_open and (r.edited or r.moved or (as.call.again and as.call.pending == null))) try askCall(fr, arena, doc);

    // hover
    const h = &as.hover;
    if (r.edited) try as.closeHover(fr);
    if (r.hover) |hv| {
        const word = wordAround(buf, hv.off);
        const same = if (h.word) |w| if (word) |x| w[0] == x[0] and w[1] == x[1] else false else word == null;
        if (!same) {
            try as.closeHover(fr);
            h.word = word;
            h.since = as.clock;
            h.anchor = hv.anchor;
        }
        if (h.word) |w| if (!h.asked) {
            if (as.clock - h.since >= Assist.hover_delay) {
                h.asked = true;
                try notesAt(fr, arena, doc, w[0]);
                h.pending = try ask.at(fr, arena, doc, w[0], "textDocument/hover");
            } else s.is_animating = true;
        };
    } else if (!h.over and h.word != null) try as.closeHover(fr);
}

/// Keeps the notes at byte `off` of `doc` for the hover box.
fn notesAt(fr: *Frame, arena: Allocator, doc: *Document, off: u64) Allocator.Error!void {
    const h = &fr.assist.hover;
    const all = try problems.notesOf(fr, arena, doc.path);
    const row = doc.buf.lineOf(off);
    const line = doc.buf.lineRange(row);
    const here = try editor.notes.at(arena, all, row, off - line.min, try doc.buf.slice(arena, line));
    const keep = h.arena.allocator();
    const out = try keep.alloc(editor.Note, here.len);
    for (here, out) |n, *o| {
        o.* = n;
        o.message = try keep.dupe(u8, n.message);
    }
    h.notes = out;
}

/// Asks for the completion of the word from `start` to the cursor.
pub fn askCompletion(fr: *Frame, arena: Allocator, doc: *Document, start: u64) Allocator.Error!void {
    const c = &fr.assist.completion;
    if (c.pending) |p| try ask.cancel(fr, p);
    c.pending = try ask.at(fr, arena, doc, doc.buf.primarySelection().cursor, "textDocument/completion");
    c.start = start;
}

/// Asks for the signature of the call the cursor is in; once the answer
/// before has come.
pub fn askCall(fr: *Frame, arena: Allocator, doc: *Document) Allocator.Error!void {
    const call = &fr.assist.call;
    if (call.pending != null) {
        call.again = true;
        return;
    }
    call.again = false;
    call.pending = try ask.at(fr, arena, doc, doc.buf.primarySelection().cursor, "textDocument/signatureHelp");
}
