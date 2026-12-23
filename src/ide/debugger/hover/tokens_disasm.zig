//! The tokens of a line of x64 disassembly in Intel syntax, for finding the
//! expression under the mouse in the Disassembly view: mnemonics and
//! registers as keywords (identifiers inside parentheses, numbers inside
//! braces), numbers, one-byte symbols, strings, and a comment from `>`.
//! Ported from the RAD Debugger's
//! `txt_token_array_from_string__disasm_x64_intel` (`src/text/text.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools; over one line.

const std = @import("std");
const tokens = @import("tokens.zig");

const Allocator = std.mem.Allocator;
const Kind = tokens.Kind;
const Token = tokens.Token;

fn isSymbol(b: u8) bool {
    return switch (b) {
        '~', '!', '%', '^', '&', '*', '(', ')', '-', '=', '+', '[', ']', '{', '}', ';', ':', '?', '/', '<', '>', ',', '.' => true,
        else => false,
    };
}

fn isSpace(b: u8) bool {
    return switch (b) {
        ' ', '\t', 0x0b, 0x0c, '\r', '\n' => true,
        else => false,
    };
}

fn isWord(b: u8) bool {
    return std.ascii.isAlphanumeric(b) or b == '_';
}

/// The tokens of `line`, in `a`.
pub fn fromLine(a: Allocator, line: []const u8) Allocator.Error![]Token {
    var out: std.ArrayList(Token) = .empty;
    var kind: Kind = .null;
    var start: usize = 0;
    var escaped = false;
    var is_char = false;
    var brace_nest: i32 = 0;
    var paren_nest: i32 = 0;
    var tick_nest: i32 = 0;
    var off: usize = 0;
    while (off <= line.len) {
        const byte: u8 = if (off < line.len) line[off] else 0;
        const next: u8 = if (off + 1 < line.len) line[off + 1] else 0;
        var ender = false;
        var advance: usize = if (kind != .null) 1 else 0;
        if (off == line.len and kind != .null) {
            ender = true;
            advance = 1;
        }
        switch (kind) {
            .null => {
                advance = 1;
                start = off;
                if (off == line.len) break;
                if (isSpace(byte)) {
                    kind = .whitespace;
                } else if (byte == '>' and brace_nest == 0 and paren_nest == 0) {
                    kind = .line_comment;
                } else if (std.ascii.isAlphabetic(byte) or byte == '_') {
                    kind = .keyword;
                } else if (byte == '\'' or byte == '"') {
                    kind = .string;
                    is_char = byte == '\'';
                } else if (byte == '`') {
                    kind = .string;
                    tick_nest += 1;
                } else if (std.ascii.isDigit(byte) or (byte == '.' and std.ascii.isDigit(next))) {
                    kind = .numeric;
                } else if (isSymbol(byte)) {
                    kind = .symbol;
                    switch (byte) {
                        '{' => brace_nest += 1,
                        '}' => brace_nest -= 1,
                        '(' => paren_nest += 1,
                        ')' => paren_nest -= 1,
                        else => {},
                    }
                } else kind = .@"error";
            },
            .whitespace => if (!isSpace(byte) or byte == '\r' or byte == '\n') {
                ender = true;
                advance = 0;
            },
            .keyword => if (!isWord(byte)) {
                ender = true;
                advance = 0;
            },
            .string => {
                const close: u8 = if (tick_nest > 0 or is_char) '\'' else '"';
                if (!escaped and byte == close) {
                    if (tick_nest > 0) tick_nest -= 1;
                    if (tick_nest == 0) ender = true;
                } else if (escaped) {
                    escaped = false;
                } else if (byte == '\\') {
                    escaped = true;
                } else if (tick_nest > 0 and byte == '`') tick_nest += 1;
            },
            .numeric => if (!std.ascii.isAlphanumeric(byte) and byte != '.') {
                ender = true;
                advance = 0;
            },
            // one byte each, as the reference's (no maximum munch)
            .symbol, .@"error" => {
                ender = true;
                advance = 0;
            },
            .line_comment => {},
            else => {},
        }
        if (ender) {
            var k = kind;
            if (brace_nest != 0 and k == .keyword) k = .numeric;
            if (paren_nest != 0 and k == .keyword) k = .identifier;
            try out.append(a, .{ .kind = k, .min = start, .max = @min(off + advance, line.len) });
            kind = .null;
            start = off + advance;
        }
        off += advance;
    }
    return out.items;
}
