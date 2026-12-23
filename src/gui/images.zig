//! The images of pictures and buttons in the designer and the preview,
//! loaded from their files beside the form's; a program built from the form
//! loads them from its resources instead (the standard files), at the same
//! sizes

const std = @import("std");

const Host = @import("Host.zig");
const kinds = @import("../form/kinds.zig");
const win32 = @import("rstd").win32.everything;

const Allocator = std.mem.Allocator;

/// Loads the image `path`, relative to the folder of the form's file
/// `form_path`, for a control of `kind` `width` by `height` pixels at
/// `dpi`: a picture's fills it; a button's icon is a small icon, its bitmap
/// its own size scaled. Null when it cannot be read.
pub fn load(gpa: Allocator, form_path: []const u8, path: []const u8, kind: kinds.Kind, width: i32, height: i32, dpi: u32) Allocator.Error!?win32.HANDLE {
    if (path.len == 0) return null;
    const dir = std.Io.Dir.path.dirname(form_path) orelse "";
    const full = try std.Io.Dir.path.join(gpa, &.{ dir, path });
    defer gpa.free(full);
    const name = try Host.widen(gpa, full);
    defer gpa.free(name);
    const icon = isIcon(path);
    const kind_of = typeOf(icon);
    if (kind == .picture) return win32.LoadImageW(null, name, kind_of, width, height, win32.LR_LOADFROMFILE);
    if (icon) return win32.LoadImageW(null, name, kind_of, win32.GetSystemMetricsForDpi(win32.SM_CXSMICON, dpi), win32.GetSystemMetricsForDpi(win32.SM_CYSMICON, dpi), win32.LR_LOADFROMFILE);
    const image = win32.LoadImageW(null, name, kind_of, 0, 0, win32.LR_LOADFROMFILE) orelse return null;
    var bitmap: win32.BITMAP = undefined;
    if (dpi == 96 or win32.GetObjectW(@ptrCast(image), @sizeOf(win32.BITMAP), &bitmap) == 0) return image;
    return win32.CopyImage(image, kind_of, win32.MulDiv(bitmap.bmWidth, @intCast(dpi), 96), win32.MulDiv(bitmap.bmHeight, @intCast(dpi), 96), win32.LR_COPYDELETEORG);
}

fn isIcon(path: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(path, ".ico");
}

fn typeOf(icon: bool) win32.GDI_IMAGE_TYPE {
    return if (icon) win32.IMAGE_ICON else win32.IMAGE_BITMAP;
}

/// Gives `window`, a picture's or a button's, the image of the file `path`
/// (`STM_SETIMAGE`, `BM_SETIMAGE`), and lets go of the one it had, of the
/// file `old`; a null image takes it away. The window owns the image from
/// then on.
pub fn set(window: win32.HWND, kind: kinds.Kind, old: []const u8, path: []const u8, image: ?win32.HANDLE) void {
    const messages: [2]u32 = if (kind == .picture) .{ win32.STM_SETIMAGE, win32.STM_GETIMAGE } else .{ win32.BM_SETIMAGE, win32.BM_GETIMAGE };
    const kind_of = typeOf(isIcon(path));
    const had = win32.SendMessageW(window, messages[0], @backingInt(kind_of), @bitCast(@intFromPtr(image)));
    free(isIcon(old), @ptrFromInt(@as(usize, @bitCast(had))));
    // a static control shows a copy of a bitmap with alpha, given back by
    // the next STM_SETIMAGE; the original is ours to let go of
    const shown = win32.SendMessageW(window, messages[1], @backingInt(kind_of), 0);
    if (image != null and @as(usize, @bitCast(shown)) != @intFromPtr(image)) free(isIcon(path), image);
}

fn free(icon: bool, image: ?win32.HANDLE) void {
    const handle = image orelse return;
    if (icon) {
        _ = win32.DestroyIcon(@ptrCast(handle));
    } else _ = win32.DeleteObject(@ptrCast(handle));
}
