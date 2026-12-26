//! What RIPTIDE knows of a project, and the processes it runs for it:
//! plain data, tested without a window.

pub const Build = @import("Build.zig");
pub const analysis = @import("analysis.zig");
pub const CompileCommands = @import("CompileCommands.zig");
pub const Process = @import("Process.zig");
pub const Project = @import("Project.zig");
pub const Settings = @import("Settings.zig");
pub const Tree = @import("Tree.zig");
pub const debugging = @import("debugging.zig");
pub const configurations = @import("configurations.zig");
pub const environment = @import("environment.zig");
pub const files = @import("files.zig");
pub const git = @import("git/__root__.zig");
pub const locations = @import("locations.zig");
pub const path_maps = @import("path_maps.zig");
pub const step_past = @import("step_past.zig");
pub const type_views = @import("type_views.zig");
pub const user_debugging = @import("user_debugging.zig");
pub const problems = @import("problems.zig");
pub const steps = @import("steps.zig");
pub const tests = @import("tests.zig");
pub const test_results = @import("test_results.zig");
pub const TestRun = @import("TestRun.zig");
pub const zig_cc = @import("zig_cc.zig");
pub const zig_protocol = @import("zig_protocol.zig");

test {
    _ = @import("_test/project.zig");
    _ = @import("_test/parts.zig");
    _ = @import("_test/problems.zig");
    _ = @import("_test/analysis.zig");
    _ = @import("_test/locations.zig");
    _ = @import("_test/building.zig");
    _ = @import("_test/tree.zig");
    _ = @import("_test/debugging.zig");
    _ = @import("_test/configurations.zig");
    _ = environment;
    _ = path_maps;
    _ = step_past;
    _ = type_views;
    _ = @import("_test/tests.zig");
    _ = @import("_test/test_run.zig");
    _ = @import("_test/git.zig");
    _ = @import("_test/git_branches.zig");
    _ = @import("_test/git_failure.zig");
    _ = @import("_test/git_under_way.zig");
    _ = @import("_test/git_hunk.zig");
    _ = @import("_test/zig_cc.zig");
}
