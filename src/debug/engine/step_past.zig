//! What Step Into goes past (#867): functions by their names and source
//! files by their paths, as patterns. RIPTIDE's own.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const rdi = rstd.rdi;
const glob = rstd.text.gitignore.glob;

/// Where an entry has both, both must match.
pub const StepPast = struct {
    /// Of the name with its namespaces and classes: `*` for any text, `?`
    /// for a byte.
    function: []const u8 = "",
    /// As `.gitignore`'s, `**` for any folders; without regard to case, `/`
    /// between names.
    file: []const u8 = "",
};

/// Whether `list` has the function at `voff`.
pub fn has(arena: Allocator, p: *const rdi.Parsed, voff: u64, list: []const StepPast) Allocator.Error!bool {
    if (list.len == 0) return false;
    const name = try rdi.local.fullyQualifiedSymbol(arena, p, p.procedureFromVoff(voff));
    const file = p.sourceFileFromLine(p.lineFromVoff(voff));
    const named = try rdi.local.pathFromPathNodeIdx(arena, p, file.file_path_node_idx);
    const path = try std.ascii.allocLowerString(arena, if (named.len != 0) named else p.normalPathFromSourceFile(file));
    std.mem.replaceScalar(u8, path, '\\', '/');
    for (list) |s| if (try matches(arena, s, name, path)) return true;
    return false;
}

/// Whether `name` is as `pattern` says, all of it.
fn isNamed(pattern: []const u8, name: []const u8) bool {
    var p: usize = 0;
    var n: usize = 0;
    // the last `*`, and where what it stands for ends so far
    var star: ?usize = null;
    var star_end: usize = 0;
    while (n < name.len) {
        if (p < pattern.len and pattern[p] == '*') {
            star = p;
            star_end = n;
            p += 1;
        } else if (p < pattern.len and (pattern[p] == '?' or pattern[p] == name[n])) {
            p += 1;
            n += 1;
        } else {
            p = (star orelse return false) + 1;
            star_end += 1;
            n = star_end;
        }
    }
    return std.mem.trimStart(u8, pattern[p..], "*").len == 0;
}

/// Whether `s` has the function `name` of the file `path`, in lower case.
pub fn matches(arena: Allocator, s: StepPast, name: []const u8, path: []const u8) Allocator.Error!bool {
    if (s.function.len == 0 and s.file.len == 0) return false;
    if (s.function.len != 0 and (name.len == 0 or !isNamed(s.function, name))) return false;
    if (s.file.len == 0) return true;
    const pattern = try std.ascii.allocLowerString(arena, s.file);
    std.mem.replaceScalar(u8, pattern, '\\', '/');
    return path.len != 0 and glob(pattern, path);
}
