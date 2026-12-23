//! The window's frames on the GPU (#494): rstd's Vulkan presenter on the
//! window's swap chain (rstd N347), the bucket drawn whole on it when
//! anything in it changed (`Damage.changed`, rstd N346), and nothing drawn
//! or presented when nothing did. The window goes back to the software
//! surface when any of it fails.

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

/// Draws `bucket` on a `width` by `height` window and presents it, when it
/// differs from the last one `damage` saw, when `force`, or when the swap
/// chain was made again; its scratch from `arena`. Whether it presented.
pub fn frame(self: *GpuFrame, gpa: Allocator, arena: Allocator, damage: *rgl.drawlist.Damage, bucket: *const rgl.drawlist.Bucket, width: u32, height: u32, force: bool) !bool {
    const changed = try damage.changed(gpa, arena, width, height, bucket);
    if (!changed and !force and !self.presenter.wantsFrame()) return false;
    const vk_surface = &self.surface.impl.vulkan;
    rgl.vulkan.clearBatches(vk_surface);
    self.surface.width = width;
    self.surface.height = height;
    rgl.render.beginFrame(&self.surface, .blank);
    try rgl.drawlist.submit(gpa, &self.surface, bucket);
    const drawn = try self.presenter.draw(gpa, vk_surface, width, height);
    return drawn == .presented;
}
