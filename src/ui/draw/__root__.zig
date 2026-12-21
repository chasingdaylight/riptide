//! The draw layer: buckets of render passes built each frame, with stacks
//! of implicit draw parameters, submitted to an rgl surface. A port of the
//! RAD Debugger's `src/draw` and the parts of `src/render/render_core` it
//! uses, commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic
//! Games Tools. Everything is allocated from a frame arena the caller owns
//! and resets; nothing here frees.

const batch = @import("batch.zig");
const geo3d = @import("geo3d.zig");
const pass = @import("pass.zig");

pub const Bucket = @import("Bucket.zig");
pub const Context = @import("Context.zig");
pub const Stack = @import("stack.zig").Stack;
pub const submit = @import("submit.zig").submit;

pub const BatchList = batch.BatchList;
pub const batch_cap = batch.default_cap;

pub const PassKind = pass.Kind;
pub const Pass = pass.Pass;
pub const PassList = pass.PassList;
pub const Group2D = pass.Group2D;
pub const UiPass = pass.Ui;
pub const BlurPass = pass.Blur;

pub const Geo3DPass = geo3d.Geo3D;
pub const MeshInst = geo3d.MeshInst;
pub const Group3DParams = geo3d.Group3DParams;
pub const Group3DNode = geo3d.Group3DNode;
pub const Topology = geo3d.Topology;
pub const VertexFlags = geo3d.VertexFlags;
pub const hashFromBytes = geo3d.hashFromBytes;

test {
    _ = @import("_test/bucket.zig");
    _ = @import("_test/submit.zig");
}
