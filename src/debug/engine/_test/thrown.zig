//! What a C++ exception threw (#874), on a program that throws through the
//! runtime of GCC and Clang and raises one as Microsoft's compiler does.

const std = @import("std");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const exception_codes = engine.exception_codes;

const Case = struct { type_name: []const u8, message: []const u8 = "" };

const microsoft: Case = .{ .type_name = "failure", .message = "it failed" };
const all = [_]Case{
    microsoft,
    .{ .type_name = "std::runtime_error", .message = "no such\nfile" },
    .{ .type_name = "shapes::odd", .message = "odd 5" },
    .{ .type_name = "shapes::plain" },
    .{ .type_name = "shapes::box<int, 2>" },
    .{ .type_name = "const char *", .message = "only text" },
    .{ .type_name = "int" },
};

test "engine: the type and the text a C++ exception threw" {
    for ([_][]const u8{ build_options.thrown_exe, build_options.thrown_x86_exe }, [_][]const Case{ &all, &.{microsoft} }) |exe, cases| {
        var h: harness.Harness = undefined;
        try h.init();
        defer h.deinit();
        var filters = exception_codes.defaults();
        for ([_][]const u8{ "win32_cpp_exception", "win32_gnu_cpp_exception" }) |name| filters.set(exception_codes.indexOfSetting(name) orelse return error.TestUnexpectedResult);
        _ = try h.push(.{ .kind = .launch, .cmd_line = &.{exe}, .no_window = true, .job = h.job.handle });
        for (cases) |x| {
            const stop = try h.waitStopped(try h.push(.{ .kind = .run, .exception_filters = filters }));
            try testing.expectEqual(engine.EventCause.interrupted_by_exception, stop.cause);
            try testing.expectEqualStrings(x.type_name, stop.thrown.type_name);
            try testing.expectEqualStrings(x.message, stop.thrown.message);
            try testing.expect(stop.thrown.object != null);
        }
        _ = try h.waitStopped(try h.push(.{ .kind = .run, .exception_filters = filters }));
        try testing.expectEqual(@as(?u64, 23), h.exitCode());
    }
}
