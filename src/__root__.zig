//! RIPTIDE: the parts of the program, for its tests and its tools

pub const Form = @import("form/Form.zig");
pub const code = @import("code/__root__.zig");
pub const codegen = @import("codegen/__root__.zig");
pub const designer = @import("designer/__root__.zig");
pub const form_file = @import("form/file.zig");
pub const kinds = @import("form/kinds.zig");
pub const main = @import("__main__.zig").main;
pub const ui = @import("ui/__root__.zig");

test {
    _ = code;
    _ = codegen;
    _ = designer;
    _ = ui;
    _ = @import("form/_test/form.zig");
    _ = @import("gui/ui_events.zig");
}
