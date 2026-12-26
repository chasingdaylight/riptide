//! Every public declaration of the evaluator analyzed, so that code no
//! test reaches yet still compiles.

const std = @import("std");
const eval = @import("../__root__.zig");

test {
    std.testing.refAllDecls(eval.core);
    std.testing.refAllDecls(eval.tables);
    std.testing.refAllDecls(eval.Ctx);
    std.testing.refAllDecls(eval.match);
    std.testing.refAllDecls(eval.maps);
    std.testing.refAllDecls(eval.scope_maps);
    std.testing.refAllDecls(eval.scope);
    std.testing.refAllDecls(eval.lenses);
    std.testing.refAllDecls(eval.debug_log);
    std.testing.refAllDecls(eval.strings);
    std.testing.refAllDecls(eval.token);
    std.testing.refAllDecls(eval.expr);
    std.testing.refAllDecls(eval.parse);
    std.testing.refAllDecls(eval.interpret);
    std.testing.refAllDecls(eval.bundles);
    std.testing.refAllDecls(eval.complete);
    std.testing.refAllDecls(eval.hooks);
    std.testing.refAllDecls(eval.types.kinds);
    std.testing.refAllDecls(eval.types.keys);
    std.testing.refAllDecls(eval.types.info);
    std.testing.refAllDecls(eval.types.cache);
    std.testing.refAllDecls(eval.types.members);
    std.testing.refAllDecls(eval.types.ops);
    std.testing.refAllDecls(eval.types.string);
    std.testing.refAllDecls(eval.types.expand);
    std.testing.refAllDecls(eval.types.lens_slice);
    std.testing.refAllDecls(eval.types.lens_list);
    std.testing.refAllDecls(eval.viz.core);
    std.testing.refAllDecls(eval.viz.View);
    std.testing.refAllDecls(eval.viz.type_info);
    std.testing.refAllDecls(eval.viz.blocks);
    std.testing.refAllDecls(eval.viz.coords);
    std.testing.refAllDecls(eval.viz.rows);
    std.testing.refAllDecls(eval.viz.hresult);
    std.testing.refAllDecls(eval.viz.leaf);
    std.testing.refAllDecls(eval.viz.string_iter);
    std.testing.refAllDecls(eval.viz.string_ptr);
    std.testing.refAllDecls(eval.ir.build);
    std.testing.refAllDecls(eval.ir.lower);
    std.testing.refAllDecls(eval.ir.location);
    std.testing.refAllDecls(eval.ir.gen);
    std.testing.refAllDecls(eval.ir.gen_access);
    std.testing.refAllDecls(eval.ir.gen_call);
    std.testing.refAllDecls(eval.ir.gen_ident);
    std.testing.refAllDecls(eval.ir.gen_leaf);
    std.testing.refAllDecls(eval.ir.gen_ops);
}
