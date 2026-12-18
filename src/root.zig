//! core Library for zig render

const std = @import("std");
pub const clibs = @import("clibs/root.zig");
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

    /// Don't know how to organize this, maybe systems_internal module should be created?
    ///
    pub fn EntityPickingSystem(
        GameWorld: type,
    ) type {
        return struct {
            pub fn drawImgui(_: *@This(), _: *GameWorld, ctx: systems.DrawImguiContext) void {
                var open = true;
                const shown = clibs.imgui.Begin("Entity Picking", &open, clibs.imgui.WINDOW_ALWAYS_AUTO_RESIZE);
                defer clibs.imgui.End();
                if (!shown) return;
                const geom = ctx.renderer.geometry orelse return;
                if (geom.entity_picker) |en| {
                    clibs.imgui.Text(
                        \\ Hovered Entity: %u
                        \\ Position: %.2f , %.2f, %.2f
                        \\ Normal: %.2f , %.2f, %.2f
                    ,
                        en.entity,
                        en.position.x,
                        en.position.y,
                        en.position.z,
                        en.normal.x,
                        en.normal.y,
                        en.normal.z,
                    );
                } else clibs.imgui.Text("No entity");
            }

            pub fn update(
                _: *@This(),
                gw: *GameWorld,
                ctx: engine.systems.UpdateContext,
            ) void {
                const geom = ctx.renderer.geometry orelse return;
                const picker = geom.entity_picker orelse return;

                const strength = 5000.0;
                if (ctx.input.mouse.clicked.contains(.left)) {
                    std.log.warn(
                        \\ CLICKED
                        \\ trying to get entity: {d}
                        \\ POS: {d}, {d}, {d}
                        \\ NORMAL: {d}, {d}, {d}
                    , .{
                        picker.entity,
                        picker.position.x,
                        picker.position.y,
                        picker.position.z,
                        picker.normal.x,
                        picker.normal.y,
                        picker.normal.z,
                    });
                    const entity = gw.entityHandle(picker.entity) catch @panic("NO ENTITY");
                    const body: *engine.world.RigidBody = (entity.accessComponentPtr(.rigid_body) catch @panic("No rigid_body component?")).rigid_body;

                    const dir = picker.normal.mul(-1.0); // into the surface
                    const impulse = bindings.box3d_usage.fromCoreVec3(dir.mul(strength));

                    clibs.box3d.Body_ApplyLinearImpulse(
                        body.id,
                        impulse,
                        bindings.box3d_usage.fromCoreVec3(picker.position),
                        true,
                    );
                }
            }
        };
    }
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
