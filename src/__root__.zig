//! RIPTIDE: the parts of the program, for its tests and its tools

pub const Form = @import("form/Form.zig");
pub const code = @import("code/__root__.zig");
pub const debug = @import("debug/__root__.zig");
pub const eval = @import("debug/eval/__root__.zig");
pub const designer = @import("designer/__root__.zig");
pub const ide = @import("ide/__root__.zig");
pub const kinds = @import("form/kinds.zig");
pub const lsp = @import("lsp/__root__.zig");
pub const packages = @import("packages/__root__.zig");
pub const project = @import("project/__root__.zig");
pub const main = @import("__main__.zig").main;
pub const syntax = @import("syntax/__root__.zig");
pub const ui = @import("ui/__root__.zig");

test {
    _ = code;
    _ = debug;
    _ = designer;
    _ = eval;
    _ = ide;
    _ = lsp;
    _ = packages;
    _ = project;
    _ = syntax;
    _ = ui;
    _ = @import("saving/_test/Saver.zig");
    _ = @import("commands/_test/init.zig");
    _ = @import("commands/_test/package.zig");
    _ = @import("form/_test/form.zig");
    _ = @import("form/_test/groups.zig");
    _ = @import("form/_test/keys.zig");
    _ = @import("form/_test/layout.zig");
    _ = @import("form/_test/pages.zig");
    _ = @import("gui/ui_events.zig");
    _ = @import("gui/process_group.zig");
    _ = @import("gui/agent_pipe.zig");
    _ = @import("gui/agent_socket.zig");
    _ = @import("gui/Interface.zig");
}
