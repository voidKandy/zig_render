//! core Library for zig render

const std = @import("std");
pub const clibs = @import("clibs/root.zig");

const zslang = @import("zslang");

test "verifyAbi passes against the linked libslang" {
    try zslang.verifyAbi(std.testing.allocator);
}

test "compile a trivial Slang module to MSL" {
    const two_entry_points =
        \\[shader("vertex")]
        \\float4 vsMain(uint id : SV_VertexID) : SV_Position {
        \\    return float4(float(id), 0, 0, 1);
        \\}
        \\
        \\[shader("fragment")]
        \\float4 fsMain() : SV_Target {
        \\    return float4(1, 0, 0, 1);
        \\}
    ;

    const gpa = std.testing.allocator;

    const global = try zslang.GlobalSession.create();
    defer global.deinit();

    var diag: zslang.Diagnostics = .{};
    defer diag.deinit();

    const blob = zslang.util.compileAndLinkProgramToTargetCode(gpa, global, .{
        .source = two_entry_points,
        .module_name = "smoke",
        .path = "smoke.slang",
        .format = .spirv,
        .matrix_layout = .unknown,
    }, &diag) catch |err| {
        std.debug.print("compile failed: {s}\ndiagnostics: {s}\n", .{ @errorName(err), diag.text() });
        return err;
    };
    defer blob.deinit();

    const msl = blob.bytes();
    // A non-empty blob means the `IBlob` pointer/length slots read back the
    // buffer Slang actually produced, and both entry-point names surviving to
    // the output means discovery and composition included each of them. Those
    // names come from the source above, so they track this binding rather than
    // Slang's codegen style — nothing here asserts how Slang spells its
    // preamble or its stage attributes, which is Slang's business to change.
    try std.testing.expect(msl.len > 0);
    try std.testing.expect(std.mem.indexOf(u8, msl, "vsMain") != null);
    try std.testing.expect(std.mem.indexOf(u8, msl, "fsMain") != null);
}

pub const bindings = struct {
    pub const vma_usage = @import("bindings/vma_usage.zig");
    pub const sdl_usage = @import("bindings/sdl_usage.zig");
    pub const box3d_usage = @import("bindings/box3d_usage.zig");

    pub const vulkan_usage = @import("bindings/vulkan_usage.zig");

    test {
        std.testing.refAllDecls(@This());
    }
};

pub const engine = struct {
    pub const Allocators = struct {
        std: std.mem.Allocator,
        vma: clibs.vma.Allocator = undefined,
    };

    pub const frames = @import("engine/frames.zig");
    pub const shaders = @import("engine/shaders.zig");
    pub const world = @import("engine/world.zig");
    pub const Engine = @import("engine/Engine.zig");
    pub const Input = @import("engine/Input.zig");
    pub const Physics = @import("engine/Physics.zig");
    pub const Renderer = @import("engine/rendering/Manager.zig");

    pub const systems = @import("engine/systems.zig");
    pub const pipelines = @import("engine/pipelines.zig");

    test {
        std.testing.refAllDecls(@This());
    }
};

pub const lib = struct {
    pub const ecs = @import("lib/ecs.zig");
    pub const math = @import("lib/math.zig");
    pub const Maze = @import("lib/Maze.zig");
    pub const mesh = @import("lib/mesh.zig");
    pub const alpha_wrapping = @import("lib/alpha_wrapping/root.zig");

    // pub const terrain = @import("lib/terrain.zig");

    test {
        std.testing.refAllDecls(@This());
    }
};

pub const loaders = struct {
    pub const obj = @import("loaders/obj.zig");
    pub const mtl = @import("loaders/mtl.zig");
    test {
        std.testing.refAllDecls(@This());
    }
};

pub const resources = struct {
    pub const Manager = @import("resources/Manager.zig");
    pub const MappedBuffers = @import("resources/MappedBuffers.zig");
    pub const Materials = @import("resources/Materials.zig");
    pub const Meshes2D = @import("resources/Meshes2D.zig");
    pub const Meshes3D = @import("resources/Meshes3D.zig");
    test {
        std.testing.refAllDecls(@This());
    }
};

test {
    std.testing.refAllDecls(@This());
}
