//! Render passes: what a bucket hands the renderer, in order. A UI pass is
//! groups of rectangle instances; a blur pass blurs what is under a
//! rectangle; a 3-D pass draws meshes.
//!
//! After `R_PassKind`, `R_PassParams_UI`, `R_PassParams_Blur`, `R_Pass`,
//! `R_PassList`, `R_BatchGroup2DNode` and `r_pass_from_kind`
//! (`src/render/render_core.h`, `render_core.c`, `render_core.mdesk`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");
const rstd = @import("rstd");
const batch = @import("batch.zig");
const geo3d = @import("geo3d.zig");

const Allocator = std.mem.Allocator;
const rect = rstd.rgl.rect;

pub const Kind = enum { ui, blur, geo3d };

/// Whether a pass of `kind` takes the next draw calls of its kind when it is
/// last (`r_pass_kind_batch_table`); a blur pass never does.
pub fn batches(kind: Kind) bool {
    return switch (kind) {
        .ui, .geo3d => true,
        .blur => false,
    };
}

/// Rectangle instances that share a texture, a filter, a transform, a clip
/// and a transparency (`R_BatchGroup2DNode`).
pub const Group2D = struct {
    params: rect.Group,
    batches: batch.BatchList(rect.Instance) = .empty,
};

pub const Ui = struct {
    /// Drawn in order.
    rects: std.ArrayList(Group2D) = .empty,
};

pub const Blur = struct {
    rect: rect.Bounds = .{},
    clip: ?rect.Bounds = null,
    blur_size: f32 = 0,
    /// Indexed by `rect.Corner`.
    corner_radii: [4]f32 = @splat(0),
};

/// A pass's kind and its parameters, which passes may share.
pub const Pass = union(Kind) {
    ui: *Ui,
    blur: *Blur,
    geo3d: *geo3d.Geo3D,
};

pub const PassList = struct {
    items: std.ArrayList(Pass) = .empty,

    pub const empty: PassList = .{};

    /// The last pass when it is of `kind` and takes more, else a new one
    /// (`r_pass_from_kind`).
    pub fn fromKind(self: *PassList, arena: Allocator, kind: Kind) Allocator.Error!*Pass {
        const n = self.items.items.len;
        if (n > 0 and batches(kind) and self.items.items[n - 1] == kind) return &self.items.items[n - 1];
        try self.items.ensureUnusedCapacity(arena, 1);
        const pass: Pass = switch (kind) {
            .ui => .{ .ui = try create(arena, Ui) },
            .blur => .{ .blur = try create(arena, Blur) },
            .geo3d => .{ .geo3d = try create(arena, geo3d.Geo3D) },
        };
        self.items.appendAssumeCapacity(pass);
        return &self.items.items[n];
    }
};

fn create(arena: Allocator, comptime T: type) Allocator.Error!*T {
    const p = try arena.create(T);
    p.* = .{};
    return p;
}
