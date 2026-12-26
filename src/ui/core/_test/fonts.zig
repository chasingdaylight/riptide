//! Test helpers: the fonts the program carries, for tests that measure or
//! draw text.

const font = @import("rstd").rgl.font.cache;
const carried = @import("carried_fonts");

pub const main = carried.main;
pub const code = carried.code;

/// The tag in `cache` of the carried font `data`.
pub fn open(cache: *font.Cache, data: []const u8) font.Face.Error!font.Tag {
    return cache.tagFromData(data);
}
