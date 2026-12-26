//! Tests: the debugger's targets and breakpoints in the project's settings,
//! read, written back and toggled (#250).

const std = @import("std");
const debugging = @import("../debugging.zig");
const Settings = @import("../Settings.zig");
const exception_codes = @import("../../debug/engine/exception_codes.zig");

const testing = std.testing;

const text =
    \\target:
    \\{
    \\  executable: "zig-out/bin/app.exe"
    \\  arguments: "--fast \"a b\""
    \\  working_directory: "C:/work"
    \\  enabled: 1
    \\}
    \\target: { executable: "C:/other.exe" }
    \\breakpoint: { source_location: "src/main.zig:12:5" }
    \\breakpoint: { source_location: "C:/abs/x.c:7", enabled: 0 }
    \\breakpoint: { address_location: "main", condition: "x == 1" }
    \\
;

test "project debugging: targets and breakpoints read from the settings" {
    var s: Settings = try .read(testing.allocator, text);
    defer s.deinit();
    const d = &s.debugging;
    try testing.expectEqual(@as(usize, 2), d.targets.items.len);
    try testing.expectEqualStrings("zig-out/bin/app.exe", d.targets.items[0].executable);
    try testing.expectEqualStrings("--fast \"a b\"", d.targets.items[0].arguments);
    try testing.expectEqualStrings("C:/work", d.targets.items[0].working_directory);
    try testing.expect(d.targets.items[0].enabled and !d.targets.items[1].enabled);
    try testing.expectEqual(@as(usize, 3), d.breakpoints.items.len);
    const b = d.breakpoints.items;
    try testing.expectEqualStrings("src/main.zig", b[0].file);
    try testing.expectEqual(@as(u32, 12), b[0].line);
    try testing.expectEqual(@as(u32, 5), b[0].column);
    try testing.expect(b[0].enabled);
    try testing.expectEqualStrings("C:/abs/x.c", b[1].file);
    try testing.expectEqual(@as(u32, 7), b[1].line);
    try testing.expect(!b[1].enabled);
    try testing.expectEqualStrings("main", b[2].address);
    try testing.expectEqualStrings("x == 1", b[2].condition);
    try testing.expectEqual(@as(u32, 0), b[2].line);
}

test "project debugging: written and read back the same" {
    var s: Settings = try .read(testing.allocator, text);
    defer s.deinit();
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    var again: Settings = try .read(testing.allocator, out);
    defer again.deinit();
    const a = &s.debugging;
    const b = &again.debugging;
    try testing.expectEqual(a.targets.items.len, b.targets.items.len);
    for (a.targets.items, b.targets.items) |x, y| {
        try testing.expectEqualStrings(x.executable, y.executable);
        try testing.expectEqualStrings(x.arguments, y.arguments);
        try testing.expectEqual(x.enabled, y.enabled);
    }
    try testing.expectEqual(a.breakpoints.items.len, b.breakpoints.items.len);
    for (a.breakpoints.items, b.breakpoints.items) |x, y| {
        try testing.expectEqualStrings(x.file, y.file);
        try testing.expectEqual(x.line, y.line);
        try testing.expectEqualStrings(x.address, y.address);
        try testing.expectEqualStrings(x.condition, y.condition);
        try testing.expectEqual(x.enabled, y.enabled);
    }
}

test "project debugging: a data breakpoint's fields, read, edited and written back" {
    var s: Settings = try .read(testing.allocator, "breakpoint: { address_location: \"total\", address_range_size: 4, break_on_write: 1 }\nbreakpoint: { address_location: \"x\", address_range_size: 3 }\n");
    defer s.deinit();
    const d = &s.debugging;
    try testing.expectEqual(4, d.breakpoints.items[0].address_range_size);
    try testing.expectEqual(0, d.breakpoints.items[1].address_range_size);
    try testing.expect(!try d.setField(.breakpoint, 1, "address_range_size", "16"));
    try testing.expect(try d.setField(.breakpoint, 1, "address_range_size", " 8 "));
    try testing.expect(try d.setField(.breakpoint, 1, "break_on_read", "1"));
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    var again: Settings = try .read(testing.allocator, out);
    defer again.deinit();
    const b = again.debugging.breakpoints.items;
    try testing.expect(b[0].break_on_write and !b[0].break_on_read and b[0].address_range_size == 4);
    try testing.expect(!b[1].break_on_write and b[1].break_on_read and b[1].address_range_size == 8);
}

test "project debugging: a line's breakpoint toggled, whatever the path's case and slashes" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var d: debugging.Debugging = .init(testing.allocator);
    defer d.deinit();
    try testing.expect(try d.toggleLine(a, "C:/proj", "src/main.zig", 4, 1));
    try testing.expect(try d.toggleLine(a, "C:/proj", "src/main.zig", 9, 1));
    try testing.expectEqual(@as(?usize, 1), try d.findLine(a, "C:/proj", "C:\\PROJ\\src\\Main.zig", 9));
    try testing.expect(!try d.toggleLine(a, "C:/proj", "c:/proj/src/main.zig", 4, 1));
    try testing.expectEqual(@as(usize, 1), d.breakpoints.items.len);
    try testing.expectEqual(@as(u32, 9), d.breakpoints.items[0].line);
    try testing.expect(try d.toggleAddress("deb_inner"));
    try testing.expect(!try d.toggleAddress("deb_inner"));
    try testing.expectEqual(@as(usize, 1), d.breakpoints.items.len);
}

test "project debugging: a path in the folder is kept relative to it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("src/Main.zig", try debugging.relative(a, "C:\\Proj", "c:\\proj\\src\\Main.zig"));
    try testing.expectEqualStrings("D:/elsewhere/x.c", try debugging.relative(a, "C:/proj", "D:/elsewhere/x.c"));
    try testing.expectEqualStrings("C:/projector/x.c", try debugging.relative(a, "C:/proj", "C:/projector/x.c"));
    const loc = debugging.parseLocation("C:/a/b.c:10:2");
    try testing.expectEqualStrings("C:/a/b.c", loc.file);
    try testing.expectEqual(@as(u32, 10), loc.line);
    try testing.expectEqual(@as(u32, 2), loc.column);
    try testing.expectEqual(@as(u32, 0), debugging.parseLocation("C:/a/b.c").line);
}

test "project debugging: watch expressions kept in order, edited, a new one added, one deleted" {
    var s: Settings = try .read(testing.allocator,
        \\watch_expression: { expression: "x + 1" }
        \\watch_expression: { expression: "s.name == \"a b\"" }
        \\
    );
    defer s.deinit();
    const d = &s.debugging;
    try testing.expectEqual(@as(usize, 2), d.watches.items.len);
    try testing.expectEqualStrings("x + 1", d.watches.items[0]);
    try testing.expectEqualStrings("s.name == \"a b\"", d.watches.items[1]);
    try d.setWatch(0, "y");
    try d.setWatch(2, "");
    try testing.expectEqual(@as(usize, 2), d.watches.items.len);
    try d.setWatch(2, "z[3]");
    d.removeWatch(1);
    d.removeWatch(5);
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    var again: Settings = try .read(testing.allocator, out);
    defer again.deinit();
    const w = again.debugging.watches.items;
    try testing.expectEqual(@as(usize, 2), w.len);
    try testing.expectEqualStrings("y", w[0]);
    try testing.expectEqualStrings("z[3]", w[1]);
}

test "project debugging: a target's console and launch arguments, and the exception filters, read and written back" {
    var s: Settings = try .read(testing.allocator,
        \\target: { executable: "a.exe", console: new, debug_subprocesses: 1 }
        \\target: { executable: "b.exe", console: what }
        \\target: { executable: "c.exe" }
        \\target: { executable: "kernel.elf", gdb: "127.0.0.1:1234", load_offset: 0x200000 }
        \\win32_integer_division_by_zero: 1
        \\win32_access_violation: 0
        \\
    );
    defer s.deinit();
    const d = &s.debugging;
    const t = d.targets.items;
    try testing.expectEqual(debugging.Console.new, t[0].console);
    try testing.expectEqual(debugging.Console.output, t[1].console);
    try testing.expectEqual(debugging.Console.output, t[2].console);
    try testing.expect(try d.setField(.target, 2, "console", "none"));
    try testing.expect(!try d.setField(.target, 2, "console", "elsewhere"));
    try testing.expect(try d.setField(.target, 2, "debug_subprocesses", "1"));
    try testing.expect(t[0].debug_subprocesses and !t[1].debug_subprocesses);
    try testing.expect(!try d.setField(.target, 3, "load_offset", "far"));
    try testing.expect(try d.setField(.target, 1, "load_offset", "4096") and try d.setField(.target, 1, "load_offset", ""));
    try testing.expect(try d.setField(.target, 3, "gdb", ":1234"));
    const extra = "{ \"MIMode\": \"gdb\", \"path\": \"C:\\\\x\" }";
    try testing.expect(try d.setField(.target, 1, "launch_arguments", extra));
    try testing.expect(exception_codes.stops(d.exception_filters, 0xc0000094));
    try testing.expect(!exception_codes.stops(d.exception_filters, 0xc0000005));
    const out = try s.write(testing.allocator);
    defer testing.allocator.free(out);
    // the defaults are not written
    try testing.expect(std.mem.find(u8, out, "win32_array_bounds_exceeded") == null);
    var again: Settings = try .read(testing.allocator, out);
    defer again.deinit();
    const b = &again.debugging;
    try testing.expectEqual(debugging.Console.new, b.targets.items[0].console);
    try testing.expectEqual(debugging.Console.none, b.targets.items[2].console);
    try testing.expect(b.targets.items[0].debug_subprocesses and !b.targets.items[1].debug_subprocesses and b.targets.items[2].debug_subprocesses);
    try testing.expectEqualStrings(":1234", b.targets.items[3].gdb);
    try testing.expectEqual(0x200000, b.targets.items[3].load_offset);
    try testing.expect(std.mem.count(u8, out, "load_offset") == 1 and std.mem.count(u8, out, "gdb:") == 1);
    try testing.expectEqualStrings(extra, b.targets.items[1].launch_arguments);
    try testing.expectEqual(d.exception_filters.mask, b.exception_filters.mask);
}
