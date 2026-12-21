//! The 3-D pass: a viewport, a camera, and mesh instances grouped by mesh,
//! texture and filter in a hash map. Kept as data: rgl does not draw these
//! passes yet (riptide#45).
//!
//! After `R_PassParams_Geo3D`, `R_Mesh3DInst`, `R_BatchGroup3DParams`,
//! `R_BatchGroup3DMap`, `R_GeoTopologyKind` and `R_GeoVertexFlags`
//! (`src/render/render_core.h`, `render_core.mdesk`) and `dr_hash_from_string`,
//! `dr_geo3d_begin` and `dr_mesh` (`src/draw/draw.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const Bucket = @import("Bucket.zig");
const batch = @import("batch.zig");

const Allocator = std.mem.Allocator;
const rgl = rstd.rgl;
const Mat4 = rgl.three.Mat4;

const zero_mat: Mat4 = .{ @splat(0), @splat(0), @splat(0), @splat(0) };

/// The reference's number of slots in a pass's mesh map.
pub const mesh_slots = 64;

pub const Topology = enum { lines, line_strip, triangles, triangle_strip };

pub const VertexFlags = packed struct(u32) {
    tex_coord: bool = false,
    normals: bool = false,
    rgb: bool = false,
    rgba: bool = false,
    _: u28 = 0,
};

pub const MeshInst = struct {
    xform: Mat4,
};

pub const Group3DParams = struct {
    vertices: []const rgl.three.Vertex,
    indices: []const u32,
    topology: Topology,
    vertex_flags: VertexFlags,
    albedo_tex: ?*const rgl.RgbaImage,
    albedo_filter: rgl.three.Filter,
    xform: Mat4 = rgl.three.identity,
};

pub const Group3DNode = struct {
    next: ?*Group3DNode = null,
    hash: u64,
    batches: batch.BatchList(MeshInst) = .empty,
    params: Group3DParams,
};

pub const Geo3D = struct {
    viewport: rgl.rect.Bounds = .{},
    clip: ?rgl.rect.Bounds = null,
    view: Mat4 = zero_mat,
    projection: Mat4 = zero_mat,
    /// Empty until the first mesh; each slot a list, newest first.
    mesh_slots: []?*Group3DNode = &.{},
};

/// The 3-D pass's viewport and camera (`dr_geo3d_begin`).
pub fn geo3dBegin(bucket: *Bucket, arena: Allocator, viewport: rgl.rect.Bounds, view: Mat4, projection: Mat4) Allocator.Error!*Geo3D {
    const params = (try bucket.passes.fromKind(arena, .geo3d)).geo3d;
    params.viewport = viewport;
    params.view = view;
    params.projection = projection;
    return params;
}

/// An instance of a mesh, in the group of its mesh, texture and filter
/// (`dr_mesh`); the caller may change it until the frame ends.
pub fn mesh(
    bucket: *Bucket,
    arena: Allocator,
    vertices: []const rgl.three.Vertex,
    indices: []const u32,
    topology: Topology,
    vertex_flags: VertexFlags,
    albedo_tex: ?*const rgl.RgbaImage,
    inst_xform: Mat4,
) Allocator.Error!*MeshInst {
    const params = (try bucket.passes.fromKind(arena, .geo3d)).geo3d;
    if (params.mesh_slots.len == 0) {
        params.mesh_slots = try arena.alloc(?*Group3DNode, mesh_slots);
        @memset(params.mesh_slots, null);
    }

    const filter = bucket.topFilter();
    const key = [_]u64{
        @intFromPtr(vertices.ptr),
        vertices.len,
        @intFromPtr(indices.ptr),
        indices.len,
        @backingInt(topology),
        @as(u32, @bitCast(vertex_flags)),
        if (albedo_tex) |t| @intFromPtr(t) else 0,
        @backingInt(filter),
    };
    const hash = hashFromBytes(std.mem.asBytes(&key));
    const slot = &params.mesh_slots[hash % params.mesh_slots.len];

    var node = slot.*;
    while (node) |n| : (node = n.next) {
        if (n.hash == hash) break;
    }
    const group = node orelse blk: {
        const n = try arena.create(Group3DNode);
        n.* = .{
            .next = slot.*,
            .hash = hash,
            .params = .{
                .vertices = vertices,
                .indices = indices,
                .topology = topology,
                .vertex_flags = vertex_flags,
                .albedo_tex = albedo_tex,
                .albedo_filter = filter,
            },
        };
        slot.* = n;
        break :blk n;
    };

    const inst = try group.batches.push(arena, batch.default_cap);
    inst.* = .{ .xform = inst_xform };
    return inst;
}

/// The djb2 hash of `bytes` (`dr_hash_from_string`).
pub fn hashFromBytes(bytes: []const u8) u64 {
    var result: u64 = 5381;
    for (bytes) |b| result = (result << 5) +% result +% b;
    return result;
}
