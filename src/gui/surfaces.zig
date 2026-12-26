//! The design surfaces of `riptide ui`'s window: one for each form a
//! designer view showed, a child window placed over the view's rectangle
//! after each build. The interface draws its menus and tooltips under
//! them, so a surface's region leaves those out; while the palette is open
//! or a tab is dragged, which may cover any part of the window, the
//! surfaces are hidden. A surface whose view is not shown is hidden.

const std = @import("std");

const Design = @import("../designer/Design.zig");
const Host = @import("Host.zig");
const ide = @import("../ide/__root__.zig");
const line = @import("table.zig");
const preview = @import("preview.zig");
const surface = @import("surface.zig");
const ui = @import("../ui/__root__.zig");
const win32 = @import("rstd").win32.everything;

const Allocator = std.mem.Allocator;
const Bounds = ui.core.Bounds;

const Surfaces = @This();

gpa: Allocator,
instance: ?win32.HINSTANCE,
/// The window the surfaces are children of
parent: win32.HWND,
procedures: *const line.Procedures,
/// Where the preview shown is kept, which outlives the surfaces
shown: *?*preview.Open,
/// One per form shown at least once; kept, hidden, while its view is not
/// shown, so that it keeps where it was scrolled to
hosts: std.ArrayList(*Host) = .empty,

/// The windows' classes are registered until `deinit`.
pub fn init(gpa: Allocator, instance: ?win32.HINSTANCE, parent: win32.HWND, procedures: *const line.Procedures, shown: *?*preview.Open) Surfaces {
    // the window classes of the common controls a form may show
    _ = win32.InitCommonControlsEx(&.{ .dwSize = @sizeOf(win32.INITCOMMONCONTROLSEX), .dwICC = .{ .PROGRESS_CLASS = 1, .BAR_CLASSES = 1, .DATE_CLASSES = 1, .LISTVIEW_CLASSES = 1, .TREEVIEW_CLASSES = 1 } });
    surface.register(instance, procedures);
    preview.register(instance, procedures);
    return .{ .gpa = gpa, .instance = instance, .parent = parent, .procedures = procedures, .shown = shown };
}

/// Destroys the surfaces; before the designs they show go.
pub fn deinit(self: *Surfaces) void {
    for (self.hosts.items) |h| h.destroy();
    self.hosts.deinit(self.gpa);
    surface.unregister();
}

/// Places the surfaces where the frame's last build showed their forms,
/// shows what the forms' designs changed, and hides the others.
pub fn place(self: *Surfaces, frame: *const ide.Frame, s: *const ui.core.State) Allocator.Error!void {
    const covered = frame.lister.open or frame.panel_frame.drag.isActive() or ide.popup.open(frame);
    var cuts: [3]win32.RECT = undefined;
    var n: usize = 0;
    const floating = [_]struct { open: bool, box: ?*ui.core.Box }{
        .{ .open = s.ctx_menu_open, .box = s.ctx_menu_root },
        .{ .open = s.ctx_menu_open and !s.submenu.key.isZero(), .box = s.submenu.root },
        .{ .open = s.tooltip_open, .box = s.tooltip_root },
    };
    for (floating) |f| if (f.open) if (f.box) |b| if (b.first != null) {
        // and its drop shadow
        cuts[n] = rectOf(b.rect.pad(b.font_size * 0.5));
        n += 1;
    };
    for (self.hosts.items) |h| if (placementOf(frame, h.design) == null or covered) hide(h);
    if (covered) return;
    for (frame.placements.items) |p| {
        const h = try self.hostOf(p.design);
        try surface.show(h);
        // inside the panel's border
        show(h, rectOf(p.rect.pad(-1)), cuts[0..n]);
        if (p.design.preview_asked) {
            p.design.preview_asked = false;
            const form = p.design.session.current();
            try preview.show(self.shown, self.gpa, self.instance, self.parent, self.procedures, &form, p.design.sourcePath());
        }
    }
}

fn placementOf(frame: *const ide.Frame, d: *const Design) ?ide.Frame.Placement {
    for (frame.placements.items) |p| if (p.design == d) return p;
    return null;
}

/// The host of `d`, made if it has none.
fn hostOf(self: *Surfaces, d: *Design) Allocator.Error!*Host {
    for (self.hosts.items) |h| if (h.design == d) return h;
    try self.hosts.ensureUnusedCapacity(self.gpa, 1);
    const h = try Host.create(self.gpa, self.instance, self.parent, d, self.procedures);
    self.hosts.appendAssumeCapacity(h);
    return h;
}

/// Has every surface follow the window to `dpi`.
pub fn rescale(self: *Surfaces, dpi: c_uint) Allocator.Error!void {
    for (self.hosts.items) |h| try h.rescale(dpi);
}

/// Destroys the surface of `d`, which is going.
pub fn forget(self: *Surfaces, d: *const Design) void {
    for (self.hosts.items, 0..) |h, i| if (h.design == d) {
        h.destroy();
        _ = self.hosts.orderedRemove(i);
        return;
    };
}

fn hide(h: *Host) void {
    const sw = h.surface orelse return;
    if (win32.IsWindowVisible(sw) == 0) return;
    surface.finish(h);
    _ = win32.ShowWindow(sw, win32.SW_HIDE);
}

/// Shows the surface at `rect`, but where `cuts` cover it.
fn show(h: *Host, rect: win32.RECT, cuts: []const win32.RECT) void {
    const sw = h.surface orelse return;
    const w = rect.right - rect.left;
    const ht = rect.bottom - rect.top;
    const moved = !std.meta.eql(rect, h.placed);
    if (moved or win32.IsWindowVisible(sw) == 0) {
        _ = win32.SetWindowPos(sw, null, rect.left, rect.top, w, ht, .{ .NOZORDER = 1, .NOACTIVATE = 1, .SHOWWINDOW = 1, .NOCOPYBITS = 1 });
        h.placed = rect;
    }
    var over: [3]win32.RECT = undefined;
    var n: usize = 0;
    for (cuts) |c| if (c.left < rect.right and rect.left < c.right and c.top < rect.bottom and rect.top < c.bottom) {
        over[n] = c;
        n += 1;
    };
    // the region again only when what covers the surface changed
    var same = n == h.cuts_len;
    for (0..n) |i| same = same and std.meta.eql(over[i], h.cuts[i]);
    if (same and !(moved and n != 0)) return;
    h.cuts_len = n;
    @memcpy(h.cuts[0..n], over[0..n]);
    if (n == 0) {
        _ = win32.SetWindowRgn(sw, null, 1);
        return;
    }
    const region = win32.CreateRectRgn(0, 0, w, ht) orelse return;
    for (over[0..n]) |c| {
        const cut = win32.CreateRectRgn(c.left - rect.left, c.top - rect.top, c.right - rect.left, c.bottom - rect.top) orelse continue;
        _ = win32.CombineRgn(region, region, cut, win32.RGN_DIFF);
        _ = win32.DeleteObject(cut);
    }
    // the window owns the region from here
    if (win32.SetWindowRgn(sw, region, 1) == 0) _ = win32.DeleteObject(region);
}

fn rectOf(b: Bounds) win32.RECT {
    return .{
        .left = @intFromFloat(@floor(b.min.x)),
        .top = @intFromFloat(@floor(b.min.y)),
        .right = @intFromFloat(@ceil(b.max.x)),
        .bottom = @intFromFloat(@ceil(b.max.y)),
    };
}
