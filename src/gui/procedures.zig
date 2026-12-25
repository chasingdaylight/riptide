//! The window procedures of the interface's own windows (the design
//! surfaces and a form's preview) and of the controls it looks at the
//! messages of. Windows keeps their addresses, so they are the window's and
//! stay where they are; each only passes its messages on to the interface
//! through the table (#782).

const win32 = @import("rstd").win32.everything;
const interface = @import("Interface.zig").table;
const line = @import("table.zig");

pub const all: line.Procedures = .{
    .windows = .init(.{
        .surface = windowProc(.surface),
        .form = windowProc(.form),
        .edge = windowProc(.edge),
        .marks = windowProc(.marks),
        .preview = windowProc(.preview),
    }),
    .controls = .init(.{ .designed = controlProc(.designed), .page_box = controlProc(.page_box) }),
};

fn windowProc(comptime kind: line.WindowKind) win32.WNDPROC {
    return struct {
        fn proc(hwnd: win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM) callconv(.winapi) win32.LRESULT {
            return interface.window(kind, hwnd, message, wparam, lparam);
        }
    }.proc;
}

fn controlProc(comptime kind: line.ControlKind) win32.SUBCLASSPROC {
    return struct {
        fn proc(hwnd: ?win32.HWND, message: u32, wparam: win32.WPARAM, lparam: win32.LPARAM, _: usize, data: usize) callconv(.winapi) win32.LRESULT {
            return interface.control(kind, hwnd orelse return 0, message, wparam, lparam, data);
        }
    }.proc;
}
