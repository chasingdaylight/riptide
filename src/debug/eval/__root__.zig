//! The debugger's expression evaluator: C-like expressions read into
//! trees, typed and lowered to IR trees and bytecode, and interpreted over
//! the stopped thread's memory and registers, with an evaluation cache;
//! and the visualizer (`viz`), which lays an evaluation out as rows and
//! writes value strings.
//! A port of the RAD Debugger's `eval` and `eval_visualization` layers at
//! d33d0a49 (MIT; Epic Games Tools); each file names the reference files
//! it ports. Nothing here is about the IDE: memory and registers come
//! through the hooks of `Ctx.Base`.

pub const core = @import("core.zig");
pub const tables = @import("tables.zig");
pub const Ctx = @import("Ctx.zig");
pub const match = @import("match.zig");
pub const maps = @import("maps.zig");
pub const scope_maps = @import("scope_maps.zig");
pub const scope = @import("scope.zig");
pub const lenses = @import("lenses.zig");
pub const cpp_types = @import("cpp_types.zig");
pub const libcxx_types = @import("libcxx_types.zig");
pub const gnu_cxx_types = @import("gnu_cxx_types.zig");
pub const zig_types = @import("zig_types.zig");
pub const debug_log = @import("debug_log.zig");
pub const strings = @import("strings.zig");
pub const token = @import("token.zig");
pub const expr = @import("expr.zig");
pub const parse = @import("parse.zig");
pub const interpret = @import("interpret.zig");
pub const entry_values = @import("entry_values.zig");
pub const bundles = @import("bundles.zig");
pub const complete = @import("complete.zig");
pub const hooks = @import("hooks.zig");
pub const types = struct {
    pub const kinds = @import("types/kinds.zig");
    pub const keys = @import("types/keys.zig");
    pub const info = @import("types/info.zig");
    pub const cache = @import("types/cache.zig");
    pub const members = @import("types/members.zig");
    pub const ops = @import("types/ops.zig");
    pub const string = @import("types/string.zig");
    pub const expand = @import("types/expand.zig");
    pub const lens_slice = @import("types/lens_slice.zig");
    pub const lens_links = @import("types/lens_links.zig");
    pub const lens_list = @import("types/lens_list.zig");
};
pub const viz = struct {
    pub const core = @import("viz/core.zig");
    pub const View = @import("viz/View.zig");
    pub const type_info = @import("viz/type_info.zig");
    pub const blocks = @import("viz/blocks.zig");
    pub const coords = @import("viz/coords.zig");
    pub const rows = @import("viz/rows.zig");
    pub const hresult = @import("viz/hresult.zig");
    pub const leaf = @import("viz/leaf.zig");
    pub const string_iter = @import("viz/string_iter.zig");
    pub const string_ptr = @import("viz/string_ptr.zig");
};
pub const ir = struct {
    pub const build = @import("ir/builder.zig");
    pub const lower = @import("ir/lower.zig");
    pub const location = @import("ir/location.zig");
    pub const gen = @import("ir/gen.zig");
    pub const gen_access = @import("ir/gen_access.zig");
    pub const gen_call = @import("ir/gen_call.zig");
    pub const gen_ident = @import("ir/gen_ident.zig");
    pub const gen_leaf = @import("ir/gen_leaf.zig");
    pub const gen_ops = @import("ir/gen_ops.zig");
};

test {
    _ = core;
    _ = tables;
    _ = Ctx;
    _ = match;
    _ = maps;
    _ = scope_maps;
    _ = scope;
    _ = lenses;
    _ = debug_log;
    _ = strings;
    _ = token;
    _ = expr;
    _ = parse;
    _ = interpret;
    _ = entry_values;
    _ = bundles;
    _ = hooks;
    _ = types.kinds;
    _ = types.keys;
    _ = types.info;
    _ = types.cache;
    _ = types.members;
    _ = types.ops;
    _ = types.string;
    _ = ir.build;
    _ = ir.lower;
    _ = ir.location;
    _ = ir.gen;
    _ = ir.gen_access;
    _ = @import("_test/parse.zig");
    _ = @import("_test/types.zig");
    _ = @import("_test/eval.zig");
    _ = @import("template_name.zig");
    _ = complete;
    _ = @import("_test/interpret.zig");
    _ = @import("_test/pieces.zig");
    _ = @import("_test/entry_values.zig");
    _ = @import("_test/lenses.zig");
    _ = @import("_test/lens_links.zig");
    _ = @import("_test/viz.zig");
    _ = @import("_test/decls.zig");
}
