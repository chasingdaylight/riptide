//! A picture's image in the designer and the preview, loaded from its file
//! beside the form's; a program built from the form loads it from its
//! resources instead (the standard files)

const std = @import("std");

const Host = @import("Host.zig");
const win32 = @import("rstd").win32.everything;

const Allocator = std.mem.Allocator;

/// Loads the image `path`, relative to the folder of the form's file
/// `form_path`, `width` by `height` pixels, as an icon or a bitmap by its
/// ending; null when it cannot be read
pub fn load(gpa: Allocator, form_path: []const u8, path: []const u8, width: i32, height: i32) Allocator.Error!?win32.HANDLE {
    if (path.len == 0) return null;
    const dir = std.Io.Dir.path.dirname(form_path) orelse "";
    const full = try std.Io.Dir.path.join(gpa, &.{ dir, path });
    defer gpa.free(full);
    const name = try Host.widen(gpa, full);
    defer gpa.free(name);
    return win32.LoadImageW(null, name, typeOf(path), width, height, win32.LR_LOADFROMFILE);
}

fn typeOf(path: []const u8) win32.GDI_IMAGE_TYPE {
    return if (std.ascii.endsWithIgnoreCase(path, ".ico")) win32.IMAGE_ICON else win32.IMAGE_BITMAP;
}

/// Gives the picture `window` the image (`STM_SETIMAGE`), of the type its
/// style says, and lets go of the one it had; null takes it away. The
/// window owns the image from then on.
pub fn set(window: win32.HWND, image: ?win32.HANDLE) void {
    const style: u32 = @bitCast(win32.GetWindowLongW(window, win32.GWL_STYLE));
    const icon = style & @as(u32, @bitCast(win32.SS_TYPEMASK)) == @as(u32, @bitCast(win32.SS_ICON));
    const kind = if (icon) win32.IMAGE_ICON else win32.IMAGE_BITMAP;
    const old = win32.SendMessageW(window, win32.STM_SETIMAGE, @backingInt(kind), @bitCast(@intFromPtr(image)));
    free(icon, @ptrFromInt(@as(usize, @bitCast(old))));
    // a static control shows a copy of a bitmap with alpha, given back by
    // the next STM_SETIMAGE; the original is ours to let go of
    const shown = win32.SendMessageW(window, win32.STM_GETIMAGE, @backingInt(kind), 0);
    if (image != null and @as(usize, @bitCast(shown)) != @intFromPtr(image)) free(icon, image);
}

fn free(icon: bool, image: ?win32.HANDLE) void {
    const handle = image orelse return;
    if (icon) {
        _ = win32.DestroyIcon(@ptrCast(handle));
    } else _ = win32.DeleteObject(@ptrCast(handle));
}
