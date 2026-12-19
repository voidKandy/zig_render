const std = @import("std");
const log = std.log;
const core = @import("core");
const shared = @import("shared");
const vku = core.bindings.vulkan_usage;
const vma_usage = core.bindings.vma_usage;
const mesh_mod = core.lib.mesh;
const math_mod = core.lib.math;
const c = core.clibs;
const vk = c.vk;
const vma = c.vma;
const checkVk = vku.checkVk;
const sdl = c.sdl;
const VkError = vku.VkError;
const Vec2 = math_mod.Vec2;
const Vec3 = math_mod.Vec3;
const Vec4 = math_mod.Vec4;
const Mat4 = math_mod.Mat4;

pub const std_options = std.Options{
    .log_level = .debug,
};

const Ecs = core.engine.Engine.Ecs(shared.SystemManager, shared.GameWorld);
const Engine = core.engine.Engine;

pub fn main(init: std.process.Init) std.mem.Allocator.Error!void {
    var a = init.arena.allocator();

    var api_version: u32 = undefined;
    _ = vk.EnumerateInstanceVersion(&api_version);
    std.debug.print(
        "Runtime Vulkan version = {}.{}.{}\n",
        .{
            vk.API_VERSION_MAJOR(api_version),
            vk.API_VERSION_MINOR(api_version),
            vk.API_VERSION_PATCH(api_version),
        },
    );

    var global_mat = core.loaders.mtl.parseFile(a, init.io, "assets/globals.mtl") catch @panic("failed to load materials file");
    defer global_mat.deinit();
    var debug_mat = core.loaders.mtl.parseFile(a, init.io, "assets/debug.mtl") catch @panic("failed to load materials file");
    defer debug_mat.deinit();

    var hud_mat = core.loaders.mtl.parseFile(a, init.io, "assets/hud.mtl") catch @panic("failed to load materials file");
    defer hud_mat.deinit();

    const all_objects = [_][]core.loaders.obj.ObjFile{
        core.loaders.obj.readObjDirectory(a, init.io, "assets/meshes") catch @panic("failed to read objects"),
    };

    const user_create_meshes = &[_]core.resources.Manager.Mesh3DCreateInfo{
        .{ .create_mesh = .{
            .info = .{
                .mesh = try core.lib.mesh.Mesh3D.box(a, 100.0, 100.0, 1.0),
                .name = "large_flat_box",
            },
        } },
    };

    defer {
        for (all_objects) |obj_files| {
            for (obj_files) |*obj|
                obj.deinit();
            a.free(obj_files);
        }

        for (user_create_meshes) |m| {
            m.create_mesh.info.mesh.deinit(a);
        }
    }

    const amt_mesh_creates = blk: {
        var total: usize = 0;
        for (all_objects) |files| total += files.len;
        break :blk total + user_create_meshes.len;
    };

    const meshes_objects = a.alloc(
        core.resources.Manager.Mesh3DCreateInfo,
        amt_mesh_creates,
    ) catch @panic("failed to alloc meshes_objects");
    defer a.free(meshes_objects);

    var k: usize = 0;

    for (all_objects) |files| {
        for (files, 0..) |*obj, i| {
            meshes_objects[i + k] = .{
                .create_mesh = .{
                    .obj = obj.*,
                },
            };
        }
        k += files.len;
    }
    for (user_create_meshes) |m| {
        meshes_objects[k] = m;
        k += 1;
    }

    const resources_ci = core.resources.Manager.CreateInfo{
        .materials_files = &[_]core.loaders.mtl.MtlFile{
            global_mat,
            debug_mat,
        },
        .meshes2D = &[_]core.resources.Manager.Mesh2DCreateInfo{},
        .meshes3D = meshes_objects,
    };
    var core_engine = Engine.init(
        a,
        init.io,
        resources_ci,
        shared.systems.Camera.CAMERA_SET_NAMES,
        null,
    );

    var ecs = Ecs{
        .entities = try shared.GameWorld.init(core_engine.allocs.std),
        .systems = shared.SystemManager{},
    };
    defer {
        ecs.entities.deinit(core_engine.allocs.std);
        ecs.systems.deinit(core_engine.allocs, core_engine.logical_device.handle, core_engine.alloc_cbs);
        core_engine.deinit();
    }

    try initSystems(core_engine.allocs.std, &ecs, &core_engine);

    core_engine.initImgui();
    ecs.registerSets(&core_engine);
    core_engine.uploadResources();
    ecs.updateSets(&core_engine);
    ecs.initPipelines(&core_engine);

    core_engine.physics.createMeshColliders(
        core_engine.allocs.std,
        &core_engine.resources.meshes3D,
    ) catch @panic("OOM");

    createEntities(a, &ecs.entities, &core_engine.resources, &core_engine.physics, &debug_mat);
    ecs.run(&core_engine);
}

fn initSystems(
    a: std.mem.Allocator,
    ecs: *Ecs,
    engine: *Engine,
) std.mem.Allocator.Error!void {
    const camera = try shared.systems.Camera.init(a, &engine.resources, engine.renderer.swapchain.extent);
    ecs.systems.addSystem(.Camera, camera);
    try ecs.systems.initSystemEntities(.Camera, &ecs.entities, &engine.resources);

    const draw_background = try shared.systems.DrawBackground.init(a, &engine.resources, engine.renderer.swapchain.extent);
    ecs.systems.addSystem(.DrawBackground, draw_background);
    try ecs.systems.initSystemEntities(.DrawBackground, &ecs.entities, &engine.resources);

    // BAD
    // system manager doesnt generate names how i thought it did :/
    ecs.systems.addSystem(.EntityPicking, try shared.EntityPicking.init(a, &engine.resources));
    try ecs.systems.initSystemEntities(.EntityPicking, &ecs.entities, &engine.resources);

    const maze_system_ci = shared.systems.Maze.CreateInfo{
        .main_camera_entity = ecs.systems.plexe.Camera.?.main_camera_entity.?,
        .push_constants = shared.systems.Maze.PushConstants{
            .width = 10,
            .height = 10,
            .pixels_per_cell = 9,
            .cell_size = 2.0,
            .seed = 123456,
            .threshold = 16,
            .maze_origin = .{
                .x = 4.0,
                .y = 0.0,
                .z = 0.0,
            },
        },
        .mesh_options = core.lib.Maze.MeshOptions{
            .cell_size = 2.0,
            .wall_height = 2.0,
            .margin = .{
                .x = 0.5,
                .y = 0.5,
                .z = 0.0,
            },
            .origin = .{
                .x = 4.0,
                .y = 0.0,
                .z = 0.0,
            },
        },
    };

    const maze = try shared.systems.Maze.init(a, &engine.resources, maze_system_ci);
    ecs.systems.addSystem(.Maze, maze);
    try ecs.systems.initSystemEntities(.Maze, &ecs.entities, &engine.resources);

    const debug = shared.systems.Debug{};
    ecs.systems.addSystem(.Debug, debug);
    try ecs.systems.initSystemEntities(.Debug, &ecs.entities, &engine.resources);
}

fn createEntities(
    a: std.mem.Allocator,
    world: *shared.GameWorld,
    resources: *const core.resources.Manager,
    physics: *const core.engine.Physics,
    debug_mtl: *const core.loaders.mtl.MtlFile,
) void {
    monkey_pile: {
        const obj_name =
            "suzanne.obj";

        const h: u32 = 5;
        const w: u32 = 5;
        const spacing: f32 = 1.5;

        for (0..h) |y| {
            for (0..w) |x| {
                const mat = debug_mtl.materials[@mod(y + x, debug_mtl.materials.len - 1)];
                const mtl_name = a.print("{s}.{s}", .{ debug_mtl.name, mat.name }) catch @panic("OOM");
                defer a.free(mtl_name);

                var ent = world.entities.register(null) catch @panic("OOM");

                ent.addComponent(.mesh3D, core.engine.world.MaterialMesh3D.fromNames(
                    resources,
                    .{ .mesh = obj_name, .material = mtl_name },
                ));

                const position = Vec3{
                    .x = @as(f32, @floatFromInt(x)) * spacing,
                    .y = @as(f32, @floatFromInt(y)) * spacing + 0.5,
                    .z = 0.0,
                };

                const tx = core.engine.world.WorldTransform{
                    .position = position,
                };
                ent.addComponent(.world_transform, tx);

                var body_def = core.clibs.box3d.DefaultBodyDef();
                body_def.type = core.clibs.box3d.BODY_TYPE_DYNAMIC;
                body_def.position = core.bindings.box3d_usage.fromCoreVec3(position);
                body_def.userData = @ptrCast(@constCast(ent.identifier));

                const body_id = core.clibs.box3d.CreateBody(physics.world, &body_def);

                ent.addComponent(.rigid_body, core.engine.world.RigidBody{
                    .id = body_id,
                });

                const hull = physics.colliders.get(obj_name).?;
                var shape_def = core.clibs.box3d.DefaultShapeDef();
                _ = core.clibs.box3d.CreateHullShape(body_id, &shape_def, hull);
            }
        }

        break :monkey_pile;
    }

    room_at_origin: {
        const names =
            .{
                "viking_room.obj",
                "debug.gray",
            };

        var ent = world.entities.register(null) catch @panic("OOM");
        ent.addComponent(.mesh3D, core.engine.world.MaterialMesh3D.fromNames(
            resources,
            .{ .mesh = names.@"0", .material = names.@"1" },
        ));

        const tx = core.engine.world.WorldTransform{};
        ent.addComponent(.world_transform, tx);

        var body_def = core.clibs.box3d.DefaultBodyDef();
        body_def.type = core.clibs.box3d.BODY_TYPE_DYNAMIC;
        body_def.userData = @ptrCast(@constCast(ent.identifier));

        const body_id = core.clibs.box3d.CreateBody(physics.world, &body_def);

        ent.addComponent(.rigid_body, core.engine.world.RigidBody{
            .id = body_id,
        });

        const hull = physics.colliders.get(names.@"0").?;
        var shape_def = core.clibs.box3d.DefaultShapeDef();
        _ = core.clibs.box3d.CreateHullShape(body_id, &shape_def, hull);
        break :room_at_origin;
    }

    floor: {
        var ent = world.entities.register(null) catch @panic("OOM");

        var tx = core.engine.world.WorldTransform{};
        tx.position = .{
            .x = 2.0,
            .y = 1.5,
            .z = -10.5,
        };
        ent.addComponent(.world_transform, tx);

        var body_def = core.clibs.box3d.DefaultBodyDef();
        body_def.type = core.clibs.box3d.BODY_TYPE_STATIC;
        body_def.position = core.bindings.box3d_usage.fromCoreVec3(tx.position);
        body_def.userData = @ptrCast(@constCast(ent.identifier));

        const body_id = core.clibs.box3d.CreateBody(physics.world, &body_def);

        ent.addComponent(.rigid_body, core.engine.world.RigidBody{
            .id = body_id,
        });

        const hull = physics.colliders.get("large_flat_box").?;
        var shape_def = core.clibs.box3d.DefaultShapeDef();
        shape_def.density = 0.0;
        _ = core.clibs.box3d.CreateHullShape(body_id, &shape_def, hull);
        break :floor;
    }

    // for (self.meshes2D.ranges.items) |ranges| {
    //     var ent = world.entities.register(null) catch @panic("OOM");
    //     ent.addComponent(.mesh2D, core.engine.world.Mesh2DComponent{
    //         .ranges = ranges,
    //     });
    // }
}
