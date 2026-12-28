const std = @import("std");

// Native model engine archive only. The app, CLI, HTTP API, integrations and
// tests live in Blood under blood/; `blood/build.sh` drives the full build.
pub fn build(b: *std.Build) void {
    const engine_build_dir = ".build/engine";
    const engine_lib = engine_build_dir ++ "/libtalk_engine_all.a";

    const cmake_configure = b.addSystemCommand(&.{
        "cmake", "-S", "engine", "-B", engine_build_dir, "-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release",
    });
    cmake_configure.has_side_effects = true;

    const cmake_build = b.addSystemCommand(&.{
        "cmake", "--build", engine_build_dir, "--target", "talk_engine_all",
    });
    cmake_build.has_side_effects = true;
    cmake_build.step.dependOn(&cmake_configure.step);

    const engine_step = b.step("engine", "Build the llama.cpp engine archive");
    engine_step.dependOn(&cmake_build.step);

    const install_lib = b.addInstallLibFile(b.path(engine_lib), "libtalk_engine_all.a");
    install_lib.step.dependOn(&cmake_build.step);
    b.getInstallStep().dependOn(&install_lib.step);
    for ([_][]const u8{ "default.metallib", "ggml-tensor.metallib" }) |lib| {
        const inst = b.addInstallBinFile(b.path(b.fmt("{s}/bin/{s}", .{ engine_build_dir, lib })), lib);
        inst.step.dependOn(&cmake_build.step);
        b.getInstallStep().dependOn(&inst.step);
    }

    const app = b.addSystemCommand(&.{ "blood/build.sh" });
    app.has_side_effects = true;
    b.step("app", "Build the native Blood TalkToMe.app").dependOn(&app.step);

    const test = b.addSystemCommand(&.{ "sh", "-c", "cd blood && blood test ." });
    test.has_side_effects = true;
    b.step("test", "Run the Blood test suite").dependOn(&test.step);
}
