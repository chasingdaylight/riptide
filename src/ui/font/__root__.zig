//! The font cache: fonts opened by path or from memory, their metrics at a
//! size, and strings laid out as runs of glyphs in atlas textures that the
//! draw layer draws as rectangles. rgl's font code (`rgl.font`) reads and
//! rasterizes the fonts in place of the reference's font provider. A port
//! of the RAD Debugger's `src/font_cache`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const types = @import("types.zig");

pub const Cache = @import("Cache.zig");
pub const Face = @import("Face.zig");
pub const Atlas = @import("Atlas.zig");

pub const Tag = types.Tag;
pub const RasterFlags = types.RasterFlags;
pub const Piece = types.Piece;
pub const Run = types.Run;
pub const Metrics = types.Metrics;
pub const emPixels = types.emPixels;

pub const OpenError = Cache.OpenError;
pub const Error = Cache.Error;

test {
    _ = @import("_test/cache.zig");
    _ = @import("_test/measure.zig");
}
