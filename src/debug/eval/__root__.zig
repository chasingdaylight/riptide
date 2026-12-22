//! The debugger's expression evaluator: C-like expressions read into
//! trees, and the type graph over the debug information's types and its
//! own. A port of the RAD Debugger's `eval` layer at d33d0a49 (MIT; Epic
//! Games Tools); each file names the reference files it ports. Nothing
//! here is about the IDE: memory and registers come through the hooks of
//! `Ctx.Base`.

pub const core = @import("core.zig");
pub const tables = @import("tables.zig");
pub const Ctx = @import("Ctx.zig");
pub const match = @import("match.zig");
pub const strings = @import("strings.zig");
pub const token = @import("token.zig");
pub const expr = @import("expr.zig");
pub const parse = @import("parse.zig");
pub const types = struct {
    pub const kinds = @import("types/kinds.zig");
    pub const keys = @import("types/keys.zig");
    pub const info = @import("types/info.zig");
    pub const cache = @import("types/cache.zig");
    pub const members = @import("types/members.zig");
    pub const ops = @import("types/ops.zig");
    pub const string = @import("types/string.zig");
};

test {
    _ = core;
    _ = tables;
    _ = Ctx;
    _ = match;
    _ = strings;
    _ = token;
    _ = expr;
    _ = parse;
    _ = types.kinds;
    _ = types.keys;
    _ = types.info;
    _ = types.cache;
    _ = types.members;
    _ = types.ops;
    _ = types.string;
    _ = @import("_test/parse.zig");
    _ = @import("_test/types.zig");
}
