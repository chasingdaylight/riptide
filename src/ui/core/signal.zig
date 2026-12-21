//! What the user did to a box this frame: a signal of flags, the modifiers
//! held and the scroll.
//!
//! After `UI_SignalFlags`, `UI_Signal`, the `ui_pressed` to `ui_committed`
//! macros and `UI_Nav` (`src/ui/ui_core.h`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const Box = @import("Box.zig");
const event = @import("event.zig");
const wm = @import("wm.zig");

/// `UI_SignalFlags`. The left, middle and right flags of a kind are
/// consecutive bits, so a button's is the left one shifted by its index.
pub const SignalFlags = u32;
pub const signal_flag = struct {
    /// Pressed while hovered.
    pub const left_pressed: SignalFlags = 1 << 0;
    pub const middle_pressed: SignalFlags = 1 << 1;
    pub const right_pressed: SignalFlags = 1 << 2;
    /// Pressed before and still held.
    pub const left_dragging: SignalFlags = 1 << 3;
    pub const middle_dragging: SignalFlags = 1 << 4;
    pub const right_dragging: SignalFlags = 1 << 5;
    /// Double-clicked before and still held.
    pub const left_double_dragging: SignalFlags = 1 << 6;
    pub const middle_double_dragging: SignalFlags = 1 << 7;
    pub const right_double_dragging: SignalFlags = 1 << 8;
    /// Triple-clicked before and still held.
    pub const left_triple_dragging: SignalFlags = 1 << 9;
    pub const middle_triple_dragging: SignalFlags = 1 << 10;
    pub const right_triple_dragging: SignalFlags = 1 << 11;
    /// Pressed before and released, in or out of the box.
    pub const left_released: SignalFlags = 1 << 12;
    pub const middle_released: SignalFlags = 1 << 13;
    pub const right_released: SignalFlags = 1 << 14;
    /// Pressed before and released in the box.
    pub const left_clicked: SignalFlags = 1 << 15;
    pub const middle_clicked: SignalFlags = 1 << 16;
    pub const right_clicked: SignalFlags = 1 << 17;
    /// Clicked before and pressed again.
    pub const left_double_clicked: SignalFlags = 1 << 18;
    pub const middle_double_clicked: SignalFlags = 1 << 19;
    pub const right_double_clicked: SignalFlags = 1 << 20;
    /// Clicked twice before and pressed again.
    pub const left_triple_clicked: SignalFlags = 1 << 21;
    pub const middle_triple_clicked: SignalFlags = 1 << 22;
    pub const right_triple_clicked: SignalFlags = 1 << 23;
    /// Focused, and activated with the keyboard.
    pub const keyboard_pressed: SignalFlags = 1 << 24;
    /// The mouse is over this box and no other takes it.
    pub const hovering: SignalFlags = 1 << 25;
    /// The mouse is over the box, which may be covered.
    pub const mouse_over: SignalFlags = 1 << 26;
    /// A change made by the user is committed.
    pub const commit: SignalFlags = 1 << 27;

    pub const pressed: SignalFlags = left_pressed | keyboard_pressed;
    pub const released: SignalFlags = left_released;
    pub const clicked: SignalFlags = left_clicked | keyboard_pressed;
    pub const double_clicked: SignalFlags = left_double_clicked;
    pub const triple_clicked: SignalFlags = left_triple_clicked;
    pub const dragging: SignalFlags = left_dragging;

    /// `button`'s flag of a kind, from its left one.
    pub fn of(left: SignalFlags, button: event.MouseButton) SignalFlags {
        return left << button.index();
    }
};

pub const PointI16 = struct { x: i16 = 0, y: i16 = 0 };

/// `UI_Signal`
pub const Signal = struct {
    box: *Box,
    /// The modifiers held, and those of the events the box took.
    event_flags: wm.Modifiers = 0,
    /// Scroll steps taken by a box that scrolls.
    scroll: PointI16 = .{},
    f: SignalFlags = 0,

    fn any(self: Signal, f: SignalFlags) bool {
        return self.f & f != 0;
    }

    pub fn pressed(self: Signal) bool {
        return self.any(signal_flag.pressed);
    }
    pub fn clicked(self: Signal) bool {
        return self.any(signal_flag.clicked);
    }
    pub fn released(self: Signal) bool {
        return self.any(signal_flag.released);
    }
    pub fn doubleClicked(self: Signal) bool {
        return self.any(signal_flag.double_clicked);
    }
    pub fn tripleClicked(self: Signal) bool {
        return self.any(signal_flag.triple_clicked);
    }
    pub fn middleClicked(self: Signal) bool {
        return self.any(signal_flag.middle_clicked);
    }
    pub fn rightClicked(self: Signal) bool {
        return self.any(signal_flag.right_clicked);
    }
    pub fn dragging(self: Signal) bool {
        return self.any(signal_flag.dragging);
    }
    pub fn hovering(self: Signal) bool {
        return self.any(signal_flag.hovering);
    }
    pub fn mouseOver(self: Signal) bool {
        return self.any(signal_flag.mouse_over);
    }
    pub fn committed(self: Signal) bool {
        return self.any(signal_flag.commit);
    }
};

/// `UI_Nav`
pub const Nav = struct {
    moved: bool = false,
    new_p: struct { x: i64 = 0, y: i64 = 0 } = .{},
};
