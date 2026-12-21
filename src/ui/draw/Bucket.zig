//! A bucket: the passes of things to draw that a frame (or a part of one,
//! put together ahead) builds, and the implicit parameters the next draw
//! calls take: texture filter, transform, clip and transparency. A
//! rectangle starts a new batch group whenever one of those stacks was
//! pushed or popped since the last one, or its texture differs.
//!
//! After `DR_Bucket`, `dr_bucket_make`, the bucket stacks (`draw.mdesk`),
//! `dr_rect`, `dr_img`, `dr_blur` and `dr_sub_bucket` (`src/draw/draw.h`,
//! `draw.c`), commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c)
//! Epic Games Tools. The text calls are in `text.zig`.

const std = @import("std");
const rstd = @import("rstd");
const batch = @import("batch.zig");
const geo3d = @import("geo3d.zig");
const pass = @import("pass.zig");
const stack = @import("stack.zig");
const text_mod = @import("text.zig");

const Allocator = std.mem.Allocator;
const rgl = rstd.rgl;
const rect_mod = rgl.rect;
const Bounds = rect_mod.Bounds;
const Filter = rgl.three.Filter;
const Instance = rect_mod.Instance;
const RGBAf32 = rgl.color.RGBAf32;
const RgbaImage = rgl.RgbaImage;
const Transform = rect_mod.Transform;

const Bucket = @This();

passes: pass.PassList = .empty,
/// Counts pushes and pops of the stacks below.
stack_gen: u64 = 0,
/// `stack_gen` as of the last rectangle.
last_cmd_stack_gen: u64 = 0,
filter: stack.Stack(Filter) = .init(.nearest),
xform: stack.Stack(Transform) = .init(rect_mod.identity),
/// Null: nothing is clipped (the reference's zero rectangle).
clip: stack.Stack(?Bounds) = .init(null),
transparency: stack.Stack(f32) = .init(0),

pub const empty: Bucket = .{};

/// A new, empty bucket (`dr_bucket_make`).
pub fn create(arena: Allocator) Allocator.Error!*Bucket {
    const b = try arena.create(Bucket);
    b.* = .empty;
    return b;
}

pub const geo3dBegin = geo3d.geo3dBegin;
pub const mesh = geo3d.mesh;
pub const text = text_mod.text;
pub const textRun = text_mod.textRun;
pub const truncatedFancyRunList = text_mod.truncatedFancyRunList;

// The stacks; push returns the value it hides, pop the value it removes, and
// pop panics when nothing is pushed.

/// `dr_push_tex2d_sample_kind`
pub fn pushFilter(self: *Bucket, arena: Allocator, v: Filter) Allocator.Error!Filter {
    defer self.stack_gen += 1;
    return self.filter.push(arena, v);
}

pub fn popFilter(self: *Bucket) Filter {
    defer self.stack_gen += 1;
    return self.filter.pop();
}

pub fn topFilter(self: *const Bucket) Filter {
    return self.filter.top();
}

pub fn pushXform(self: *Bucket, arena: Allocator, v: Transform) Allocator.Error!Transform {
    defer self.stack_gen += 1;
    return self.xform.push(arena, v);
}

pub fn popXform(self: *Bucket) Transform {
    defer self.stack_gen += 1;
    return self.xform.pop();
}

pub fn topXform(self: *const Bucket) Transform {
    return self.xform.top();
}

pub fn pushClip(self: *Bucket, arena: Allocator, v: ?Bounds) Allocator.Error!?Bounds {
    defer self.stack_gen += 1;
    return self.clip.push(arena, v);
}

pub fn popClip(self: *Bucket) ?Bounds {
    defer self.stack_gen += 1;
    return self.clip.pop();
}

pub fn topClip(self: *const Bucket) ?Bounds {
    return self.clip.top();
}

pub fn pushTransparency(self: *Bucket, arena: Allocator, v: f32) Allocator.Error!f32 {
    defer self.stack_gen += 1;
    return self.transparency.push(arena, v);
}

pub fn popTransparency(self: *Bucket) f32 {
    defer self.stack_gen += 1;
    return self.transparency.pop();
}

pub fn topTransparency(self: *const Bucket) f32 {
    return self.transparency.top();
}

/// A rectangle of one color, drawn without the group's texture (`dr_rect`).
/// The instance stays valid, and may be changed, until the frame ends.
pub fn rect(self: *Bucket, arena: Allocator, dst: Bounds, color: RGBAf32, corner_radius: f32, border_thickness: f32, edge_softness: f32) Allocator.Error!*Instance {
    const ui = (try self.passes.fromKind(arena, .ui)).ui;
    const group = if (self.lastGroup(ui)) |g| g else try self.newGroup(arena, ui, null);
    return self.push(arena, group, .{
        .dst = dst,
        .colors = @splat(color),
        .corner_radii = @splat(corner_radius),
        .border_thickness = border_thickness,
        .edge_softness = edge_softness,
        .omit_texture = true,
    });
}

/// The part `src` of `texture`, tinted by `color` (`dr_img`). A group
/// without a texture takes this one; a different texture starts a group.
pub fn img(self: *Bucket, arena: Allocator, dst: Bounds, src: Bounds, texture: ?*const RgbaImage, color: RGBAf32, corner_radius: f32, border_thickness: f32, edge_softness: f32) Allocator.Error!*Instance {
    const ui = (try self.passes.fromKind(arena, .ui)).ui;
    var group = self.lastGroup(ui);
    if (group) |g| {
        if (g.params.texture == null) {
            g.params.texture = texture;
        } else if (g.params.texture != texture) {
            group = null;
        }
    }
    const g = group orelse try self.newGroup(arena, ui, texture);
    return self.push(arena, g, .{
        .dst = dst,
        .src = src,
        .colors = @splat(color),
        .corner_radii = @splat(corner_radius),
        .border_thickness = border_thickness,
        .edge_softness = edge_softness,
    });
}

/// A blur of what is under `area`, in a pass of its own (`dr_blur`).
pub fn blur(self: *Bucket, arena: Allocator, area: Bounds, blur_size: f32, corner_radius: f32) Allocator.Error!*pass.Blur {
    const params = (try self.passes.fromKind(arena, .blur)).blur;
    params.* = .{
        .rect = area,
        .clip = self.topClip(),
        .blur_size = blur_size,
        .corner_radii = @splat(corner_radius),
    };
    return params;
}

/// Appends `src`'s passes, its rectangle groups under this bucket's
/// transform and within its clip (`dr_sub_bucket`). The groups share
/// `src`'s instances; other passes share its parameters.
pub fn subBucket(self: *Bucket, arena: Allocator, src: *const Bucket) Allocator.Error!void {
    const dst_clip = self.topClip();
    const xform = self.topXform();
    for (src.passes.items.items) |src_pass| {
        const dst_pass = try self.passes.fromKind(arena, std.meta.activeTag(src_pass));
        switch (dst_pass.*) {
            .ui => |dst_ui| {
                const src_groups = src_pass.ui.rects.items;
                try dst_ui.rects.ensureUnusedCapacity(arena, src_groups.len);
                for (src_groups) |src_group| {
                    var params = src_group.params;
                    params.xform = xform;
                    if (params.clip) |c| params.clip = transformBounds(c, xform);
                    if (dst_clip) |dc| params.clip = if (params.clip) |c| intersect(dc, c) else dc;
                    dst_ui.rects.appendAssumeCapacity(.{ .params = params, .batches = try src_group.batches.share(arena) });
                }
            },
            .blur, .geo3d => dst_pass.* = src_pass,
        }
    }
}

/// The current UI pass's last group, if the stacks have not changed since
/// the last rectangle.
fn lastGroup(self: *const Bucket, ui: *pass.Ui) ?*pass.Group2D {
    const n = ui.rects.items.len;
    if (n == 0 or self.stack_gen != self.last_cmd_stack_gen) return null;
    return &ui.rects.items[n - 1];
}

fn newGroup(self: *const Bucket, arena: Allocator, ui: *pass.Ui, texture: ?*const RgbaImage) Allocator.Error!*pass.Group2D {
    try ui.rects.append(arena, .{ .params = .{
        .texture = texture,
        .filter = self.topFilter(),
        .xform = self.topXform(),
        .clip = self.topClip(),
        .transparency = self.topTransparency(),
    } });
    return &ui.rects.items[ui.rects.items.len - 1];
}

fn push(self: *Bucket, arena: Allocator, group: *pass.Group2D, inst: Instance) Allocator.Error!*Instance {
    const p = try group.batches.push(arena, batch.default_cap);
    p.* = inst;
    self.last_cmd_stack_gen = self.stack_gen;
    return p;
}

/// Both corners of `b` through `m` (the reference's `xform_3f32` on each).
fn transformBounds(b: Bounds, m: Transform) Bounds {
    return .{ .min = transformPoint(b.min, m), .max = transformPoint(b.max, m) };
}

fn transformPoint(p: rgl.geometry.PointF32, m: Transform) rgl.geometry.PointF32 {
    return .{
        .x = m[0][0] * p.x + m[0][1] * p.y + m[0][2],
        .y = m[1][0] * p.x + m[1][1] * p.y + m[1][2],
    };
}

fn intersect(a: Bounds, b: Bounds) Bounds {
    return .{
        .min = .{ .x = @max(a.min.x, b.min.x), .y = @max(a.min.y, b.min.y) },
        .max = .{ .x = @min(a.max.x, b.max.x), .y = @min(a.max.y, b.max.y) },
    };
}
