//! Draws a finished bucket on an rgl surface.
//!
//! After `dr_submit_bucket` (`src/draw/draw.c`) and the UI pass of
//! `r_window_submit` (`src/render/d3d11/render_d3d11.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const rstd = @import("rstd");
const Bucket = @import("Bucket.zig");

const rgl = rstd.rgl;

/// Each UI pass's groups in order, each group's instances in order.
pub fn submit(surface: *rgl.Surface, bucket: *const Bucket) !void {
    for (bucket.passes.items.items) |pass| switch (pass) {
        .ui => |ui| for (ui.rects.items) |group| {
            for (group.batches.batches.items) |b| try rgl.render.drawRects(surface, group.params, b.items());
        },
        // rgl has no blur and no mesh drawing yet (riptide#45)
        .blur, .geo3d => {},
    };
}
