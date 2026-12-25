//! The window's frames on the GPU (#494): rstd's Vulkan presenter on the
//! window's swap chain (rstd N347), drawing again only the box around what
//! changed in the bucket (`Damage.region`; #506) over the last frame its
//! canvas keeps, and nothing drawn or presented when nothing changed. The
//! window goes back to the software surface when any of it fails.

const std = @import("std");
const rstd = @import("rstd");

const rgl = rstd.rgl;
const gpu = rgl.vulkan.gpu;
const win32 = rstd.win32.everything;
const Allocator = std.mem.Allocator;

const GpuFrame = @This();

/// Lives in place, so on the heap.
presenter: *gpu.Presenter,
/// What a frame draws, recorded for the presenter.
surface: rgl.Surface,
/// Where `writeShown` writes the frame `capture` asked for.
shown: ?struct { io: std.Io, prefix: []const u8, n: usize } = null,

/// The presenter for the window `hwnd` of `instance`; fails where Vulkan,
/// a device or the window's surface cannot be had.
pub fn open(gpa: Allocator, instance: win32.HINSTANCE, hwnd: win32.HWND) !GpuFrame {
    const p = try gpa.create(gpu.Presenter);
    errdefer gpa.destroy(p);
    try p.init(gpa, .{ .hinstance = @ptrCast(instance), .hwnd = @ptrCast(hwnd) });
    errdefer p.deinit(gpa);
    return .{ .presenter = p, .surface = try .init(gpa, 1, 1, .{ .vulkan = .{} }) };
}

pub fn close(self: *GpuFrame, gpa: Allocator) void {
    self.surface.deinit(gpa);
    self.presenter.deinit(gpa);
    gpa.destroy(self.presenter);
}

/// The device's name, as its driver gives it.
pub fn deviceName(self: *const GpuFrame) []const u8 {
    return self.presenter.device.name();
}

/// Draws what changed in `bucket` since the last one `damage` saw on a
/// `width` by `height` window and presents it; when `force` (Windows asks
/// for a repaint) or when the swap chain was made again, the whole frame is
/// shown again, drawing only what changed. Its scratch from `arena`.
/// Whether it presented.
pub fn frame(self: *GpuFrame, gpa: Allocator, arena: Allocator, damage: *rgl.drawlist.Damage, bucket: *const rgl.drawlist.Bucket, width: u32, height: u32, force: bool) !bool {
    const p = self.presenter;
    if (force) p.showAll();
    const change = try damage.region(gpa, arena, width, height, bucket);
    if (change == null and !p.wantsFrame()) return false;
    const region: ?gpu.Renderer.Region = if (change) |c| .{ .part = .{ .box = c.box, .again = c.again } } else null;
    const vk_surface = &self.surface.impl.vulkan;
    // a canvas that keeps no frame, or one made again, draws all of this one
    if (region != null or !p.kept or p.stale) {
        rgl.vulkan.clearBatches(vk_surface);
        self.surface.width = width;
        self.surface.height = height;
        rgl.render.beginFrame(&self.surface, .blank);
        try rgl.drawlist.submit(gpa, &self.surface, bucket);
    }
    const drawn = try p.drawRegion(gpa, vk_surface, width, height, region);
    // not drawn: all of the next frame is
    if (drawn == .no_area) damage.invalidate();
    return drawn == .presented;
}

/// Asks for the next frame, which `writeShown` writes to `prefix` with `n`
/// after it: the canvas with `.png`, and the swap chain's image as presented
/// with `-shown.png`; for checks, as `PrintWindow` leaves a swap chain out.
/// Where the swap chain's images cannot be read, the last frame's canvas
/// alone, at once.
pub fn capture(self: *GpuFrame, gpa: Allocator, io: std.Io, prefix: []const u8, n: usize) !void {
    self.presenter.captureShown() catch {
        var image = try self.presenter.readback(gpa);
        defer image.deinit(gpa);
        return writePng(gpa, io, &image, prefix, n, "");
    };
    self.shown = .{ .io = io, .prefix = prefix, .n = n };
}

/// After a frame: what `capture` asked for, once presented.
pub fn writeShown(self: *GpuFrame, gpa: Allocator) !void {
    const s = self.shown orelse return;
    var image = try self.presenter.takeShown(gpa) orelse return;
    defer image.deinit(gpa);
    self.shown = null;
    var canvas = try self.presenter.readback(gpa);
    defer canvas.deinit(gpa);
    try writePng(gpa, s.io, &canvas, s.prefix, s.n, "");
    try writePng(gpa, s.io, &image, s.prefix, s.n, "-shown");
}

fn writePng(gpa: Allocator, io: std.Io, image: *const rgl.RgbaImage, prefix: []const u8, n: usize, suffix: []const u8) !void {
    const png = try rgl.codecs.png.encode(gpa, image);
    defer gpa.free(png);
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const path = try std.fmt.bufPrint(&buf, "{s}{d}{s}.png", .{ prefix, n, suffix });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = png });
}
