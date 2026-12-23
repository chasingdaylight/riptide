//! The Terminal view's shells (#297): their pseudo terminals (`rstd.pty`,
//! `shell_pty.zig`), their screens, and the keys that go to them.

pub const Profiles = @import("Profiles.zig");
pub const Pty = @import("Pty.zig");
pub const detect = @import("detect.zig");
pub const Terminals = @import("Terminals.zig");
pub const input = @import("input.zig");
pub const shell_pty = @import("shell_pty.zig");
pub const Wake = @import("../../project/Process.zig").Wake;

test {
    _ = @import("_test/input.zig");
    _ = @import("_test/palette.zig");
    _ = @import("_test/profiles.zig");
    _ = @import("_test/row_draw.zig");
    _ = @import("_test/select.zig");
    _ = @import("_test/shell_pty.zig");
}
