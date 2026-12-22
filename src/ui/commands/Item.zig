//! A row of a lister that is not a command: a file, a recent project; the
//! one chosen runs `command` with `string`, as the RAD Debugger's lister
//! rows of its other queries (`query:recent_projects`, `query:source_files`)
//! run their command on what they show.

/// What the row shows: a name, and after it, smaller, where it is.
name: []const u8,
detail: []const u8 = "",
/// The command chosen, and its string.
command: []const u8,
string: []const u8 = "",
