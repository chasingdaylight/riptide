//! A console program the engine's tests debug: started without a window
//! in a job, it prints nothing, reads nothing and exits with 13 on its own.
//! `mark:` comments name the lines the tests find.

const std = @import("std");

var counter: u32 = 0;
threadlocal var tls_value: u32 = 5;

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

pub fn main() u8 {
    var v: u32 = 1; // mark: main_first
    std.mem.doNotOptimizeAway(&v);
    // mark: main_no_code
    counter = outer(v); // mark: main_call
    return @intCast(counter); // mark: main_return
}
