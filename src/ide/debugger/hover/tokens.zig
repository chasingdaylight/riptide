//! The tokens of a line of code, for finding the expression under the
//! mouse: whitespace, identifiers and keywords, numbers, symbols split by
//! the longest of the language's symbols, and C's comments, strings and
//! preprocessor lines by its rules. Ported from the RAD Debugger's
//! `txt_token_array_from_lang_kind_string` (`src/text/text.c`) and its
//! tables for C and Zig (`src/text/generated/text.meta.c`, generated from
//! `text.mdesk`; copied here, not generated), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools. The
//! reference reads a whole file; here one line, so a block comment that
//! begins on a line before is not seen.

const std = @import("std");
const syntax = @import("../../../syntax/__root__.zig");
const tokens_disasm = @import("tokens_disasm.zig");

const Allocator = std.mem.Allocator;

/// `TXT_TokenKind`.
pub const Kind = enum { null, @"error", whitespace, keyword, identifier, numeric, string, char, symbol, line_comment, block_comment, meta };

/// A token: its kind and its bytes in the line.
pub const Token = struct { kind: Kind, min: usize, max: usize };

/// `TXT_LangKind`: a file's language, or the disassembly's; none for a
/// text with no tokens.
pub const Lang = enum {
    none,
    c,
    zig,
    disasm_x64_intel,

    pub fn fromLanguage(l: syntax.Language) Lang {
        return switch (l) {
            .c => .c,
            .zig => .zig,
            .markdown, .markdown_inline => .none,
        };
    }

    /// The language of a file named `path`.
    pub fn fromPath(path: []const u8) Lang {
        return if (syntax.Language.fromPath(path)) |l| .fromLanguage(l) else .none;
    }
};

/// `TXT_TokenizerRule`: a token from `open` to `close`, inside the rule
/// numbered `parent` (from 1; 0 for none).
const Rule = struct { kind: Kind, open: []const u8, close: []const u8, close_advance: usize, parent: usize = 0 };

/// `txt_tokenizer_rules__c`; Zig has none.
const c_rules = [_]Rule{
    .{ .kind = .line_comment, .open = "//", .close = "\n", .close_advance = 0 },
    .{ .kind = .block_comment, .open = "/*", .close = "*/", .close_advance = 2 },
    .{ .kind = .meta, .open = "#", .close = "\n", .close_advance = 0 },
    .{ .kind = .string, .open = "\"", .close = "\"", .close_advance = 1 },
    .{ .kind = .string, .open = "'", .close = "'", .close_advance = 1 },
    .{ .kind = .string, .open = "\"", .close = "\"", .close_advance = 1, .parent = 3 },
    .{ .kind = .string, .open = "<", .close = ">", .close_advance = 1, .parent = 3 },
};

/// `txt_keywords__c`.
const c_keywords = [_][]const u8{
    "auto",   "break",  "case",     "char",   "const",    "continue", "default",  "do",
    "double", "else",   "enum",     "extern", "float",    "for",      "goto",     "if",
    "int",    "long",   "register", "return", "short",    "signed",   "sizeof",   "static",
    "struct", "switch", "typedef",  "union",  "unsigned", "void",     "volatile", "while",
};

/// `txt_keywords__zig`.
const zig_keywords = [_][]const u8{
    "addrspace", "align",       "allowzero", "and",       "anyframe",    "anytype",        "asm",      "async",
    "await",     "break",       "callconv",  "catch",     "comptime",    "const",          "continue", "defer",
    "else",      "enum",        "errdefer",  "error",     "export",      "extern",         "fn",       "for",
    "if",        "inline",      "noalias",   "nosuspend", "noinline",    "opaque",         "or",       "orelse",
    "packed",    "pub",         "resume",    "return",    "linksection", "struct",         "suspend",  "switch",
    "test",      "threadlocal", "try",       "union",     "unreachable", "usingnamespace", "var",      "volatile",
    "while",
};

/// `txt_multichar_symbols__c`, which Zig's lines use too.
const multichar_symbols = [_][]const u8{ "<<", ">>", "<=", ">=", "==", "!=", "&&", "||", "|=", "&=", "^=", "~=", "+=", "-=", "*=", "/=", "%=", "<<=", ">>=", "->" };

fn isSymbolByte(b: u8) bool {
    return switch (b) {
        '~', '!', '%', '^', '&', '*', '(', ')', '-', '=', '+', '[', ']', '{', '}', ':', ';', ',', '.', '<', '>', '/', '?', '|' => true,
        else => false,
    };
}

fn isSpace(b: u8) bool {
    return switch (b) {
        ' ', '\t', '\r', '\n', 0x0b, 0x0c => true,
        else => false,
    };
}

/// The rule numbered from 1 that a task with `rule` is in: 0 for none.
fn ruleNum(rule: ?usize) usize {
    return if (rule) |r| r + 1 else 0;
}

/// The rule of `rules` opened by `s` inside `active`.
fn opener(rules: []const Rule, s: []const u8, active: ?usize) ?usize {
    for (rules, 0..) |r, i| if (r.parent == ruleNum(active) and std.mem.eql(u8, r.open, s)) return i;
    return null;
}

/// A token begun and not yet ended.
const Task = struct { rule: ?usize, kind: Kind, start: usize };

/// `txt_token_array_from_lang_kind_string` over `line`, in `a`.
pub fn fromLine(a: Allocator, lang: Lang, line: []const u8) Allocator.Error![]Token {
    var out: std.ArrayList(Token) = .empty;
    switch (lang) {
        .none => return out.items,
        .disasm_x64_intel => return tokens_disasm.fromLine(a, line),
        .c, .zig => {},
    }
    const rules: []const Rule = if (lang == .c) &c_rules else &.{};
    const keywords: []const []const u8 = if (lang == .c) &c_keywords else &zig_keywords;
    var stack: std.ArrayList(Task) = .empty;
    var idx: usize = 0;
    while (idx <= line.len) {
        const byte: u8 = if (idx < line.len) line[idx] else 0;
        const next: u8 = if (idx + 1 < line.len) line[idx + 1] else 0;
        const two = [2]u8{ byte, next };
        const new_needed = stack.items.len == 0;
        const active: ?usize = if (stack.getLastOrNull()) |t| t.rule else null;

        // a rule's opener, two bytes before one, else a token by its first byte
        var new_rule = opener(rules, &two, active);
        if (new_rule == null) new_rule = opener(rules, two[0..1], active);
        var new_kind: Kind = if (new_rule) |r| rules[r].kind else .null;
        if (stack.items.len == 0 and new_rule == null) {
            if (isSpace(byte)) {
                new_kind = .whitespace;
            } else if (byte == '_' or byte == '$' or std.ascii.isAlphabetic(byte)) {
                new_kind = .identifier;
            } else if (std.ascii.isDigit(byte) or (byte == '.' and std.ascii.isDigit(next))) {
                new_kind = .numeric;
            } else if (isSymbolByte(byte)) new_kind = .symbol;
        }

        // the end of the token begun
        var ender_pad: usize = 0;
        var ender_found = false;
        if (stack.getLastOrNull()) |t| if (idx > t.start) {
            if (idx == line.len) {
                ender_found = true;
            } else if (t.rule) |r| {
                const close = rules[r].close;
                if (std.mem.eql(u8, two[0..1], close) or std.mem.eql(u8, &two, close)) {
                    ender_found = true;
                    ender_pad = rules[r].close_advance;
                }
            } else ender_found = switch (t.kind) {
                .whitespace => !isSpace(byte),
                .identifier => !std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '$' and byte < 128,
                .numeric => !std.ascii.isAlphanumeric(byte) and byte != '_' and byte != '.' and byte != '\'',
                .symbol => !isSymbolByte(byte),
                else => false,
            };
        };

        // a token begun inside another ends the other, which goes on after it
        var keep_top = false;
        if (stack.getLastOrNull()) |t| if (new_kind != .null and idx > t.start) {
            keep_top = !ender_found;
            ender_found = true;
        };

        if (ender_found) {
            const top = &stack.items[stack.items.len - 1];
            var token: Token = .{ .kind = top.kind, .min = top.start, .max = @min(idx + ender_pad, line.len) };
            if (!keep_top) {
                _ = stack.pop();
                if (stack.items.len != 0) stack.items[stack.items.len - 1].start = idx + ender_pad;
            } else top.start = idx + ender_pad;
            if (token.max > token.min and line[token.max - 1] == '\r') token.max -= 1;
            try emit(a, &out, line, keywords, token);
        }

        if (new_kind != .null) {
            try stack.append(a, .{ .rule = new_rule, .kind = new_kind, .start = idx });
        } else if (new_needed and idx < line.len) try out.append(a, .{ .kind = .@"error", .min = idx, .max = idx + 1 });

        if (!ender_found) idx += 1;
        idx += ender_pad;
    }
    return out.items;
}

/// Puts `token` onto `out`: an identifier that is a keyword as one, a
/// run of symbols split by the longest symbols first listed.
fn emit(a: Allocator, out: *std.ArrayList(Token), line: []const u8, keywords: []const []const u8, token: Token) Allocator.Error!void {
    var t = token;
    switch (t.kind) {
        .identifier => {
            for (keywords) |k| if (std.mem.eql(u8, line[t.min..t.max], k)) {
                t.kind = .keyword;
            };
            try out.append(a, t);
        },
        .symbol => {
            const s = line[t.min..t.max];
            var off: usize = 0;
            while (off < s.len) {
                var next_off = off + 1;
                for (multichar_symbols) |m| if (std.mem.startsWith(u8, s[off..], m)) {
                    next_off = off + m.len;
                    break;
                };
                try out.append(a, .{ .kind = .symbol, .min = t.min + off, .max = t.min + next_off });
                off = next_off;
            }
        },
        else => try out.append(a, t),
    }
}
