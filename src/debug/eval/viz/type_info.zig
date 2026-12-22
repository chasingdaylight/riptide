//! Whether a type expands or can be edited, and the visualizer's rule of
//! a lens. Ported from the RAD Debugger's
//! `eval_visualization/eval_visualization_core.c` ("Type Info Helpers",
//! `ev_expand_rule_from_type_key` and `ev_eval_is_expandable`) at
//! d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore irtree

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const cache = @import("../types/cache.zig");
const ops = @import("../types/ops.zig");
const viz = @import("core.zig");

const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const TypeKey = core.TypeKey;
const ExpandRuleTable = viz.ExpandRuleTable;

/// `ev_expansion_type_from_key`: the first lens in `type_key`'s chain
/// that expands its own way (by a hook of its type or a rule of `rules`),
/// skipping other lenses and meta types; zero where there is none.
pub fn expansionTypeFromKey(c: *Ctx, rules: *const ExpandRuleTable, type_key: TypeKey) Error!TypeKey {
    var key = type_key;
    while (!key.isZero()) : (key = try ops.direct(c, key)) {
        const kind = keys.kindFromKey(key);
        if (kind == .lens) {
            const t = try cache.typeFromKey(c, key);
            if (t.expand.info != null or rules.fromString(t.name) != &viz.nil_expand_rule) return key;
        } else if (!kind.isMeta()) {
            break;
        }
    }
    return .zero;
}

/// `ev_type_key_and_mode_is_expandable`: an enum expands only as a type.
pub fn typeKeyAndModeIsExpandable(c: *Ctx, rules: *const ExpandRuleTable, type_key: TypeKey, mode: core.Mode) Error!bool {
    if (!(try expansionTypeFromKey(c, rules, type_key)).isZero()) return true;
    const kind = keys.kindFromKey(try ops.defaultExpansionTypeFromKey(c, type_key));
    return switch (kind) {
        .@"enum" => mode == .null,
        .null => false,
        else => true,
    };
}

/// `ev_type_key_is_editable`: basic types, pointers, and arrays of
/// characters (as text).
pub fn typeKeyIsEditable(c: *Ctx, type_key: TypeKey) Error!bool {
    var t_key = type_key;
    while (true) : (t_key = try ops.direct(c, t_key)) {
        const t = try cache.typeFromKey(c, t_key);
        if (t.flags & core.TypeFlag.is_not_editable != 0) return false;
        switch (t.kind) {
            .null, .function => return false,
            .array => {
                if (t.flags & core.TypeFlag.is_not_text != 0) return false;
                const element = keys.kindFromKey(try ops.unwrap(c, t_key, ops.Unwrap.all));
                return switch (element) {
                    .u8, .u16, .u32, .s8, .s16, .s32, .uchar8, .uchar16, .uchar32, .char8, .char16, .char32 => true,
                    else => false,
                };
            },
            else => if (t.kind.isBasic() or kinds.isPointerOrRef(t.kind)) return true,
        }
    }
}

/// `ev_expand_rule_from_type_key`: the rule of the first lens in the
/// chain that `rules` has one for.
pub fn ruleFromTypeKey(c: *Ctx, rules: *const ExpandRuleTable, type_key: TypeKey) Error!*const viz.ExpandRule {
    var k = try ops.unwrap(c, type_key, ops.Unwrap.meta);
    while (keys.kindFromKey(k) == .lens) : (k = try ops.direct(c, try ops.unwrap(c, k, ops.Unwrap.meta))) {
        const t = try cache.typeFromKey(c, k);
        const candidate = rules.fromString(t.name);
        if (candidate != &viz.nil_expand_rule) return candidate;
    }
    return &viz.nil_expand_rule;
}

/// `ev_eval_is_expandable`: by a lens's rule, or by its type.
pub fn evalIsExpandable(c: *Ctx, rules: *const ExpandRuleTable, eval: core.Eval) Error!bool {
    if (try ruleFromTypeKey(c, rules, eval.irtree.type_key) != &viz.nil_expand_rule) return true;
    return typeKeyAndModeIsExpandable(c, rules, eval.irtree.type_key, eval.irtree.mode);
}
