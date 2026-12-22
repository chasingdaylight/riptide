//! Tokens of an expression's text. Ported from the RAD Debugger's
//! `eval/eval_parse.c` ("Tokenization Functions") at d33d0a49 (MIT; Epic
//! Games Tools).

const std = @import("std");
const core = @import("core.zig");

const Allocator = std.mem.Allocator;
const Token = core.Token;
const TokenKind = core.TokenKind;

/// `e_multichar_symbol_strings`.
pub const multichar_symbols = [_][]const u8{ "<<", ">>", "->", "<=", ">=", "==", "!=", "&&", "||", "=>" };

fn isSymbolByte(b: u8) bool {
    return switch (b) {
        '~', '!', '%', '^', '&', '*', '(', ')', '-', '=', '+', '[', ']', '{', '}', ':', ';', ',', '.', '<', '>', '/', '?', '|', '#', '@' => true,
        else => false,
    };
}

/// `e_token_array_from_text`. A symbol run `--` ends the tokens: what
/// follows is for other uses.
pub fn fromText(a: Allocator, text: []const u8) Allocator.Error![]Token {
    var tokens: std.ArrayList(Token) = .empty;
    var start: usize = 0;
    var active: TokenKind = .null;
    var started_with_tick = false;
    var escaped = false;
    var exp = false;
    var comment_explicit_ender = false;
    var idx: usize = 0;
    var advance: usize = 0;
    lex: while (idx <= text.len) : (idx += advance) {
        const byte: u8 = if (idx < text.len) text[idx] else 0;
        const next: u8 = if (idx + 1 < text.len) text[idx + 1] else 0;
        const next2: u8 = if (idx + 2 < text.len) text[idx + 2] else 0;
        advance = 1;
        var formed = false;
        var end_pad: usize = 0;
        switch (active) {
            .null => {
                if (std.ascii.isAlphabetic(byte) or byte == '_' or byte == '`' or byte == '$') {
                    active = .identifier;
                    start = idx;
                    started_with_tick = byte == '`';
                } else if (std.ascii.isDigit(byte) or (byte == '.' and std.ascii.isDigit(next))) {
                    active = .numeric;
                    start = idx;
                } else if (byte == '"') {
                    active = .string_literal;
                    start = idx;
                } else if (byte == '\'') {
                    active = .char_literal;
                    start = idx;
                } else if (isSymbolByte(byte)) {
                    // `/` is a symbol byte, so the reference's comment starters below never fire
                    active = .symbol;
                    start = idx;
                } else if (byte == '/' and next == '/') {
                    active = .comment;
                    start = idx;
                    comment_explicit_ender = false;
                } else if (byte == '/' and next == '*') {
                    active = .comment;
                    start = idx;
                    comment_explicit_ender = true;
                }
            },
            .identifier => {
                if (byte == ':' and next == ':' and (std.ascii.isAlphabetic(next2) or next2 == '_' or next2 == '<')) {
                    // C++ namespaces: the scope operator is part of the name
                    advance = 2;
                } else if ((byte == '\'' or byte == '`') and started_with_tick) {
                    started_with_tick = false;
                    advance = 1;
                } else if (byte == '<') {
                    // C++ templates: to the matching `>`, or the name alone without one
                    var nest: i64 = 1;
                    var idx2 = idx + 1;
                    while (idx2 <= text.len) : (idx2 += 1) {
                        if (idx2 < text.len and text[idx2] == '<') {
                            nest += 1;
                        } else if (idx2 < text.len and text[idx2] == '>') {
                            nest -= 1;
                            if (nest == 0) {
                                advance = idx2 + 1 - idx;
                                break;
                            }
                        } else if (idx2 == text.len and nest != 0) {
                            formed = true;
                            advance = 0;
                            break;
                        }
                    }
                } else if (!std.ascii.isAlphanumeric(byte) and byte != '_' and !started_with_tick and byte != '@' and byte != '$') {
                    advance = 0;
                    formed = true;
                }
            },
            .numeric => {
                if (exp and (byte == '+' or byte == '-')) {} else if (!std.ascii.isAlphanumeric(byte) and byte != '.' and byte != ':') {
                    advance = 0;
                    formed = true;
                } else {
                    exp = byte == 'e';
                }
            },
            .string_literal, .char_literal => {
                const quote: u8 = if (active == .string_literal) '"' else '\'';
                if (!escaped and byte == '\\') {
                    escaped = true;
                } else if (escaped) {
                    escaped = false;
                } else if (byte == quote) {
                    advance = 1;
                    formed = true;
                    end_pad = 1;
                }
            },
            .symbol => {
                if (!isSymbolByte(byte)) {
                    advance = 0;
                    formed = true;
                }
            },
            .comment => {
                if (byte == 0) {
                    formed = true;
                } else if (comment_explicit_ender and byte == '*' and next == '/') {
                    formed = true;
                    advance = 2;
                }
            },
        }

        if (formed) {
            if (active != .symbol or idx == start + 1) {
                try tokens.append(a, .{ .kind = active, .range = .{ .min = start, .max = idx + end_pad } });
            } else if (idx == start + 2 and text[start] == '-' and text[start + 1] == '-') {
                break :lex;
            } else {
                // maximum munch over the symbols of more than one byte
                var idx2 = start;
                while (idx2 < idx) {
                    var adv2: usize = 1;
                    for (multichar_symbols) |sym| {
                        if (std.mem.eql(u8, text[idx2..@min(idx2 + sym.len, text.len)], sym)) {
                            adv2 = sym.len;
                            break;
                        }
                    }
                    try tokens.append(a, .{ .kind = active, .range = .{ .min = idx2, .max = idx2 + adv2 } });
                    idx2 += adv2;
                }
            }
            active = .null;
        }
    }
    return tokens.toOwnedSlice(a);
}

/// `e_token_at_it`: the token at `i`, or the zero token past the end.
pub fn at(tokens: []const Token, i: usize) Token {
    return if (i < tokens.len) tokens[i] else .{};
}

/// The token's text.
pub fn str(text: []const u8, t: Token) []const u8 {
    const lo = @min(t.range.min, text.len);
    const hi = @min(@max(t.range.max, lo), text.len);
    return text[lo..hi];
}
