//! A console program the engine's tests debug: started without a window
//! in a job, it prints nothing, reads nothing and exits with 13 on its own.
//! `mark:` comments name the lines the tests find; `views` has a value of
//! each of Zig's types the debugger shows its own way (#257).

const std = @import("std");

var counter: u32 = 0;
threadlocal var tls_value: u32 = 5;

const Shape = union(enum) { circle: f32, square: u32, none };
const Fault = error{ Bad, Worse };

noinline fn inner(v: u32) u32 {
    const r = v * 2 + tls_value; // mark: inner_body
    return r;
}

noinline fn middle(v: u32) u32 {
    const r = inner(v + 1); // mark: middle_call
    return r + 1;
}

noinline fn outer(v: u32) u32 {
    const r = middle(v + 1); // mark: outer_call
    return r + 1;
}

noinline fn views(v: u32) void {
    var bytes = [_]u32{ v, v + 1, v + 2 };
    var slice: []u32 = &bytes;
    var name: [:0]const u8 = "zed";
    var maybe: ?u32 = v;
    var none: ?u32 = null;
    var good: Fault!u32 = v;
    var bad: Fault!u32 = error.Worse;
    var shape: Shape = .{ .square = v };
    var blank: Shape = .none;
    std.mem.doNotOptimizeAway(&slice);
    std.mem.doNotOptimizeAway(&name);
    std.mem.doNotOptimizeAway(&maybe);
    std.mem.doNotOptimizeAway(&none);
    std.mem.doNotOptimizeAway(&good);
    std.mem.doNotOptimizeAway(&bad);
    std.mem.doNotOptimizeAway(&shape);
    std.mem.doNotOptimizeAway(&blank); // mark: views_end
}

pub fn main() u8 {
    var v: u32 = 1; // mark: main_first
    std.mem.doNotOptimizeAway(&v);
    // mark: main_no_code
    counter = outer(v); // mark: main_call
    views(counter);
    return @intCast(counter); // mark: main_return
}
