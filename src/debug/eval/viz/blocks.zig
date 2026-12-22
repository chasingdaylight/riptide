//! The block tree of an evaluation: a block of rows for each expanded
//! node, made breadth first from the view's expansion state. Ported from
//! the RAD Debugger's `eval_visualization/eval_visualization_core.c`
//! (`ev_block_tree_from_eval`) at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore irtree

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const ops = @import("../types/ops.zig");
const expand = @import("../types/expand.zig");
const bundles = @import("../bundles.zig");
const viz = @import("core.zig");
const type_info = @import("type_info.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const View = @import("View.zig");
const Error = core.Error;
const Eval = core.Eval;
const Key = viz.Key;
const Block = viz.Block;

/// One node to expand: an evaluation under `parent_block`.
const Task = struct {
    next: ?*Task = null,
    parent_block: *Block,
    eval: Eval,
    /// The next of a chain of sibling expressions (`a, b`).
    next_expr: *core.Expr = core.expr_nil,
    child_id: u64,
    split_relative_idx: u64 = 0,
    default_expanded: bool = false,
    force_expanded: bool = false,
    depth: i32 = 0,
};

/// `ev_block_tree_from_eval`: the root row, and a block for each expanded
/// node below it. `a` holds the tree; it is meant to be an arena.
pub fn fromEval(c: *Ctx, a: Allocator, rules: *const viz.ExpandRuleTable, view: *View, filter: []const u8, root_eval: Eval) Error!viz.BlockTree {
    var tree: viz.BlockTree = .{};
    var scratch_state: std.heap.ArenaAllocator = .init(c.gpa);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();

    // the root block
    const root = try newBlock(a);
    root.key = Key.root();
    root.eval = root_eval;
    root.row_count = 1;
    tree.root = root;
    tree.total_row_count += 1;
    tree.total_item_count += 1;

    var start: Task = .{ .parent_block = root, .eval = root_eval, .next_expr = root_eval.expr.next, .child_id = 1 };
    var last_task: *Task = &start;
    var task: ?*Task = &start;
    while (task) |t| : (task = t.next) {
        const key = Key.make(t.parent_block.key.hash(), t.child_id);

        // expanded by the view, or by default (the view then collapses it)
        const expand_node = view.expandNodeFromKey(key);
        var is_expanded = if (expand_node) |n| n.expanded else false;
        if (t.default_expanded or t.force_expanded) is_expanded = !is_expanded;
        if (!is_expanded) continue;

        const mode = t.eval.irtree.mode;
        var eval = t.eval;

        // pointers expand what they point at
        {
            const type_key = try ops.unwrap(c, eval.irtree.type_key, ops.Unwrap.modifiers | ops.Unwrap.meta);
            if (kinds.isPointerOrRef(keys.kindFromKey(type_key))) eval = try bundles.evalWrap(c, eval, "*($)");
        }

        // the type it expands as
        const expansion_type_key = try type_info.expansionTypeFromKey(c, rules, eval.irtree.type_key);
        if (!expansion_type_key.isZero()) eval.irtree.type_key = expansion_type_key;

        const type_expand_rule = try expand.ruleFromTypeKey(c, eval.irtree.type_key);
        const viz_expand_rule = try type_info.ruleFromTypeKey(c, rules, eval.irtree.type_key);
        if (viz_expand_rule == &viz.nil_expand_rule and !try type_info.typeKeyAndModeIsExpandable(c, rules, eval.irtree.type_key, mode)) continue;

        // the filter applies at the top only
        const task_filter = if (t.depth == 0) filter else "";

        const type_expand_info = try type_expand_rule.info(c, a, eval, task_filter);
        const viz_expand_info = try viz_expand_rule.info(c, a, view, task_filter, eval.expr);

        var row_count = type_expand_info.expr_count;
        if (viz_expand_rule != &viz.nil_expand_rule) row_count = viz_expand_info.row_count;
        row_count = @min(0x0fffffffffffffff, row_count);

        // a single item (a visualizer) has no child expansions
        const allow_child_expansions = !viz_expand_info.single_item;

        var block = viz.block_nil;
        if (row_count != 0) {
            block = try newBlock(a);
            pushBack(t.parent_block, block);
            block.parent = t.parent_block;
            block.key = key;
            block.split_relative_idx = t.split_relative_idx;
            block.eval = eval;
            block.filter = task_filter;
            block.type_expand_info = type_expand_info;
            block.type_expand_rule = type_expand_rule;
            block.viz_expand_info = viz_expand_info;
            block.viz_expand_rule = viz_expand_rule;
            block.row_count = row_count;
            tree.total_row_count += row_count;
            tree.total_item_count += if (viz_expand_info.single_item) 1 else row_count;
        }

        // the children the view has expanded, sorted by number
        var child_keys: []Key = &.{};
        var child_nums: []u64 = &.{};
        if (allow_child_expansions and !viz_expand_info.rows_default_expanded and row_count != 0) {
            if (expand_node) |node| {
                var count: usize = 0;
                var it = node.first;
                while (it) |ch| : (it = ch.next) count += 1;
                child_keys = try scratch.alloc(Key, count);
                child_nums = try scratch.alloc(u64, count);
                var needs_sort = false;
                it = node.first;
                var idx: usize = 0;
                while (it) |ch| : ({
                    it = ch.next;
                    idx += 1;
                }) {
                    child_keys[idx] = ch.key;
                    child_nums[idx] = type_expand_rule.num_from_id(type_expand_info.user_data, ch.key.child_id);
                    if (child_nums[idx] != child_keys[idx].child_id) needs_sort = true;
                }
                if (needs_sort) sortByNum(child_keys, child_nums);
            }
        }

        // every row, where rows are expanded by default
        if (allow_child_expansions and child_keys.len == 0 and (viz_expand_info.rows_default_expanded or expand_node == null)) {
            const count: usize = @intCast(viz_expand_info.row_count);
            child_keys = try scratch.alloc(Key, count);
            child_nums = try scratch.alloc(u64, count);
            for (child_keys, child_nums, 0..) |*k, *num, idx| {
                const child_id = type_expand_rule.id_from_num(type_expand_info.user_data, idx + 1);
                k.* = Key.make(key.hash(), child_id);
                num.* = idx + 1;
            }
        }

        // a task for each expanded child
        for (child_keys, child_nums) |child_key, split_num| {
            const split_relative_idx = split_num -% 1;
            if (split_relative_idx >= row_count) continue;
            if (!viz_expand_info.rows_default_expanded and !view.expansionFromKey(child_key)) continue;
            var child_eval: [1]Eval = .{.nil};
            try type_expand_rule.range(c, a, type_expand_info.user_data, eval, task_filter, .{ .min = split_relative_idx, .max = split_relative_idx + 1 }, &child_eval);
            const nt = try scratch.create(Task);
            nt.* = .{
                .parent_block = block,
                .eval = child_eval[0],
                .child_id = child_key.child_id,
                .split_relative_idx = split_relative_idx,
                .default_expanded = viz_expand_info.rows_default_expanded,
                .depth = t.depth + 1,
            };
            last_task.next = nt;
            last_task = nt;
        }

        // the next expression of a chain, right after this one
        if (!t.next_expr.isNil()) {
            const nt = try scratch.create(Task);
            nt.* = .{
                .next = t.next,
                .parent_block = t.parent_block,
                .eval = try bundles.evalFromExpr(c, t.next_expr),
                .next_expr = t.next_expr.next,
                .child_id = t.child_id + 1,
                .default_expanded = t.default_expanded,
                .force_expanded = true,
                .depth = t.depth,
            };
            if (last_task == t) last_task = nt;
            t.next = nt;
        }
    }
    return tree;
}

/// A block copied from the nil block, linked to it.
fn newBlock(a: Allocator) Allocator.Error!*Block {
    const b = try a.create(Block);
    b.* = viz.block_nil.*;
    return b;
}

/// `DLLPushBack_NPZ` with the nil block as the end.
fn pushBack(parent: *Block, b: *Block) void {
    if (parent.first.isNil()) {
        parent.first = b;
        parent.last = b;
        b.next = viz.block_nil;
        b.prev = viz.block_nil;
    } else {
        parent.last.next = b;
        b.prev = parent.last;
        b.next = viz.block_nil;
        parent.last = b;
    }
}

/// The reference's selection sort of the children by number.
fn sortByNum(child_keys: []Key, child_nums: []u64) void {
    for (0..child_nums.len) |idx1| {
        var min_idx2: usize = 0;
        var min_num = child_nums[idx1];
        for (idx1 + 1..child_nums.len) |idx2| {
            if (child_nums[idx2] < min_num) {
                min_idx2 = idx2;
                min_num = child_nums[idx2];
            }
        }
        if (min_idx2 != 0) {
            std.mem.swap(Key, &child_keys[idx1], &child_keys[min_idx2]);
            std.mem.swap(u64, &child_nums[idx1], &child_nums[min_idx2]);
        }
    }
}
