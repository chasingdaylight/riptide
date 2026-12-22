//! The keys a menu item's shortcut can be, as the standard files' key
//! enumeration has them, and the shortcut's text as a menu shows it
//! (`Ctrl+Shift+S`), which the properties also read.

const std = @import("std");

/// In the order of the standard files' enumeration; `none` for no shortcut
pub const Key = enum {
    none,
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
    d0,
    d1,
    d2,
    d3,
    d4,
    d5,
    d6,
    d7,
    d8,
    d9,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    f13,
    f14,
    f15,
    f16,
    f17,
    f18,
    f19,
    f20,
    f21,
    f22,
    f23,
    f24,
    insert,
    delete,
    home,
    end,
    page_up,
    page_down,
    left,
    up,
    right,
    down,
    space,
    enter,
    escape,
    backspace,
    tab,
    plus,
    minus,
    comma,
    period,
};

pub const Shortcut = struct {
    key: Key = .none,
    ctrl: bool = false,
    shift: bool = false,
    alt: bool = false,

    pub fn eql(a: Shortcut, b: Shortcut) bool {
        return a.key == b.key and a.ctrl == b.ctrl and a.shift == b.shift and a.alt == b.alt;
    }
};

/// The key's name as a menu shows it
pub fn name(key: Key) []const u8 {
    return names[@backingInt(key)];
}

/// In `Key`'s order, as the standard files have them
pub const names = [_][]const u8{
    "",     "A",     "B",     "C",    "D",         "E",    "F",    "G",    "H",   "I",
    "J",    "K",     "L",     "M",    "N",         "O",    "P",    "Q",    "R",   "S",
    "T",    "U",     "V",     "W",    "X",         "Y",    "Z",    "0",    "1",   "2",
    "3",    "4",     "5",     "6",    "7",         "8",    "9",    "F1",   "F2",  "F3",
    "F4",   "F5",    "F6",    "F7",   "F8",        "F9",   "F10",  "F11",  "F12", "F13",
    "F14",  "F15",   "F16",   "F17",  "F18",       "F19",  "F20",  "F21",  "F22", "F23",
    "F24",  "Ins",   "Del",   "Home", "End",       "PgUp", "PgDn", "Left", "Up",  "Right",
    "Down", "Space", "Enter", "Esc",  "Backspace", "Tab",  "+",    "-",    ",",   ".",
};

comptime {
    std.debug.assert(names.len == @typeInfo(Key).@"enum".field_names.len);
}

/// Writes the shortcut as a menu shows it: `Ctrl+Shift+S`; nothing for none
pub fn format(writer: *std.Io.Writer, shortcut: Shortcut) std.Io.Writer.Error!void {
    if (shortcut.key == .none) return;
    if (shortcut.ctrl) try writer.writeAll("Ctrl+");
    if (shortcut.shift) try writer.writeAll("Shift+");
    if (shortcut.alt) try writer.writeAll("Alt+");
    try writer.writeAll(name(shortcut.key));
}

/// The shortcut `text` says, as `format` writes it, in any case; empty is none
pub fn parse(text: []const u8) error{BadShortcut}!Shortcut {
    var out: Shortcut = .{};
    const trimmed = std.mem.trim(u8, text, " \t");
    if (trimmed.len == 0) return out;
    var rest = trimmed;
    while (true) {
        // the last part is the key, which may itself be `+`
        const plus = std.mem.findScalar(u8, rest, '+') orelse break;
        if (plus == rest.len - 1 and plus == 0) break;
        const part = rest[0..plus];
        if (std.ascii.eqlIgnoreCase(part, "ctrl")) {
            out.ctrl = true;
        } else if (std.ascii.eqlIgnoreCase(part, "shift")) {
            out.shift = true;
        } else if (std.ascii.eqlIgnoreCase(part, "alt")) {
            out.alt = true;
        } else return error.BadShortcut;
        rest = rest[plus + 1 ..];
    }
    for (std.enums.values(Key)[1..]) |key| {
        if (std.ascii.eqlIgnoreCase(rest, name(key))) {
            out.key = key;
            return out;
        }
    }
    return error.BadShortcut;
}
