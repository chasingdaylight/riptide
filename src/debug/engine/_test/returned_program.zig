//! `returned.c` in Zig: its structures are returned as its compiler likes.

const Pair = struct { first: u64, second: u64, count: u32 };

var total: u32 = 0;
const total_ptr: *volatile u32 = &total;

noinline fn stop() void {
    total_ptr.* +%= 1; // mark: stop
}

noinline fn number(v: u32) u32 {
    stop();
    return v * 7;
}

noinline fn half(v: f64) f64 {
    stop();
    return v / 2;
}

noinline fn pair(v: u32) Pair {
    stop();
    return .{ .first = v, .second = v + 1, .count = v + 2 };
}

pub fn main() void {
    total_ptr.* += number(6);
    total_ptr.* += @trunc(half(5));
    total_ptr.* += pair(3).count;
}
