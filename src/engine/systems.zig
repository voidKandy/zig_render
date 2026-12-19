const std = @import("std");
const core = @import("../root.zig");
const log = std.log.scoped(.systems);
const vk = core.clibs.vk;

pub const UpdateContext = struct {
    dt: f32,
    input: core.engine.Input,
    window: *core.clibs.sdl.Window,
    renderer: *core.engine.Renderer,
    pub fn fromEngine(engine: *core.engine.Engine, dt: f32) @This() {
        return .{
            .renderer = &engine.renderer,
            .window = engine.window,
            .input = engine.input,
            .dt = dt,
        };
    }
};
pub const DrawImguiContext = struct {
    window: *core.clibs.sdl.Window,
    resources: *const core.resources.Manager,
    renderer: *const core.engine.Renderer,

    pub fn fromEngine(
        engine: *core.engine.Engine,
    ) @This() {
        return .{
            .window = engine.window,
            .resources = &engine.resources,
            .renderer = &engine.renderer,
        };
    }
};

/// Types passed as `Systems` are expected to implement the
/// functions described in `SystemHook` the signatures of these functions should match the
/// signatures of these functions as they are declared within the type returned by `SystemManager`
pub fn SystemManager(
    World: type,
    Systems: []const type,
) type {
    const SystemHook = enum {
        deinit,
        initEntities,
        update,
        drawImgui,
        registerSets,
        updateSets,
        syncResources,
        syncWorld,
        initComputePipelines,
        recordComputeCommands,

        const Signatures = std.EnumMap(@This(), ?std.lang.Type.Fn);

        inline fn getSignatures(T: type, is_root_type: bool) Signatures {
            var sigs = Signatures.initFull(null);
            for (std.meta.tags(@This())) |t| {
                if (@hasDecl(T, @tagName(t))) {
                    const Fn = @TypeOf(@field(T, @tagName(t)));
                    if (@typeInfo(Fn) != .@"fn") @compileError(std.fmt.comptimePrint(
                        "field '{s}' of '{s}' exists but is not a function",
                        .{ @tagName(t), @typeName(T) },
                    ));

                    const func = @typeInfo(Fn).@"fn";
                    if (is_root_type)
                        switch (t) {
                            .updateSets, .registerSets => sigs.put(t, removeSelf(func)),
                            else => sigs.put(t, normalizeSelf(func)),
                        }
                    else switch (t) {
                        .updateSets, .registerSets => sigs.put(t, func),
                        else => sigs.put(t, normalizeSelf(func)),
                    }
                }
            }

            return sigs;
        }
    };

    const SystemType: struct { tag: type, plexe: type } = blk: {
        var names: [Systems.len][]const u8 = undefined;
        var values: [Systems.len]u32 = undefined;
        var types: [Systems.len]type = undefined;
        for (Systems, 0..) |T, i| {
            names[i] = shortTypeName(@typeName(T));
            values[i] = @intCast(i);
            types[i] = ?T;
        }

        // for (names) |n| {
        //     @compileLog(std.fmt.comptimePrint(
        //         \\ SYSTEM NAME: '{s}'
        //     , .{n}));
        // }
        break :blk .{
            .tag = @Enum(u32, .exhaustive, &names, &values),
            .plexe = @Struct(
                .auto,
                null,
                &names,
                &types,
                &@splat(.{}),
            ),
        };
    };

    const Manager = struct {
        // TODO improve?
        /// used by consumers passed a type returned by this function
        /// to ensure correct types are passed
        pub const IS_SYSTEM_MANAGER: bool = true;
        pub const SystemPlexe = SystemType.plexe;
        pub const SystemTag = SystemType.tag;
        pub const ALL_TAGS = std.enums.values(SystemTag);

        inline fn defaultPlexe() SystemPlexe {
            var self: SystemPlexe = undefined;
            for (@typeInfo(SystemPlexe).@"struct".field_names) |f| {
                @field(self, f) = null;
            }
            return self;
        }

        const SYSTEM_TYPES: std.EnumArray(SystemTag, type) = blk: {
            var arr: std.EnumArray(SystemType.tag, type) = undefined;
            for (Systems, 0..) |T, i| {
                arr.set(@fromBackingInt(@intCast(i)), T);
            }
            break :blk arr;
        };

        const SystemHooks = std.EnumArray(SystemTag, SystemHook.Signatures);

        const SIGNATURES = SystemHook.getSignatures(@This(), true);

        comptime {
            @setEvalBranchQuota(100_000);
            if (SIGNATURES.bits.mask !=
                std.StaticBitSet(std.enums.values(SystemHook).len).full.mask)
            {
                var missing: []const u8 = "";
                for (std.meta.tags(SystemHook)) |tag| {
                    if (!SIGNATURES.contains(tag)) {
                        missing = missing ++ (if (missing.len == 0) "" else ", ") ++ @tagName(tag);
                    }
                }
                @compileError(std.fmt.comptimePrint(
                    "Manager type must implement all functions declared in SystemHook, missing: {s}",
                    .{missing},
                ));
            }

            for (std.meta.tags(SystemTag)) |tag| {
                const T = SYSTEM_TYPES.get(tag);
                var sigs = SystemHook.getSignatures(T, false);

                var present: []const u8 = "";
                for (std.meta.tags(SystemHook)) |hook| {
                    if (sigs.contains(hook)) {
                        present = present ++ (if (present.len == 0) "" else ", ") ++ @tagName(hook);
                    }
                }
                // PLEASE DONT REMOVE
                // @compileLog(std.fmt.comptimePrint("{s}: [{s}]", .{ @typeName(T), present }));

                var iter = sigs.iterator();
                while (iter.next()) |v| {
                    if (SIGNATURES.get(v.key).?) |myFunc| {
                        if (v.value.* != null and !fnEql(myFunc, v.value.*.?)) @compileError(
                            std.fmt.comptimePrint(
                                \\ type '{s}' has an incorrect '{s}' function declaration.
                                \\ expected: {s}
                                \\ got:      {s}
                            , .{
                                @typeName(T),
                                @tagName(v.key),
                                formatFnSig(myFunc),
                                if (v.value.*) |f| formatFnSig(f) else "null",
                            }),
                        );
                    }
                }
            }
        }

        pub fn addSystem(self: *@This(), comptime which: SystemTag, sys: SYSTEM_TYPES.get(which)) void {
            @field(self.plexe, @tagName(which)) = sys;
        }

        pub fn initSystemEntities(
            self: *@This(),
            comptime which: SystemTag,
            world: *World,
            resources: *const core.resources.Manager,
        ) std.mem.Allocator.Error!void {
            const T = SYSTEM_TYPES.get(which);
            if (@hasDecl(T, "initEntities")) {
                try @as(*T, &@field(self.plexe, @tagName(which)).?).initEntities(world, resources);
            } else log.warn(
                \\ Tried to initEntities on a system which lacks the declaration: '{s}'
            , .{@typeName(T)});
        }

        plexe: SystemPlexe = defaultPlexe(),

        pub fn updateSets(
            self: @This(),
            device: vk.Device,
            allocated_resources: *core.resources.Manager.AllocatedData,
        ) void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name)) {
                    if (@field(self.plexe, @tagName(tag)) != null)
                        SYSTEM_TYPES.get(tag).updateSets(device, allocated_resources);
                }
            }
        }

        pub fn registerSets(
            self: @This(),
            a: std.mem.Allocator,
            device: vk.Device,
            resources: *core.resources.Manager,
            alloc_cbs: ?*vk.AllocationCallbacks,
        ) std.mem.Allocator.Error!void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag)) != null)
                        try SYSTEM_TYPES.get(tag).registerSets(a, device, resources, alloc_cbs);
            }
        }

        pub fn deinit(
            self: *@This(),
            allocs: core.engine.Allocators,
            device: vk.Device,
            alloc_cbs: ?*vk.AllocationCallbacks,
        ) void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag))) |*f| f.deinit(allocs, device, alloc_cbs);
            }
        }

        pub fn update(self: *@This(), world: *World, ctx: UpdateContext) void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag))) |*f| f.update(world, ctx);
            }
        }

        pub fn drawImgui(self: *@This(), world: *World, ctx: DrawImguiContext) void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag))) |*f| f.drawImgui(world, ctx);
            }
        }

        pub fn syncResources(
            self: *@This(),
            allocated_resources: core.resources.Manager.AllocatedData,
            frame_idx: usize,
        ) void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag))) |*f| f.syncResources(allocated_resources, frame_idx);
            }
        }

        /// This function should not mutate world
        /// unfortunately the implementation requires a non const *
        /// to World in order to do anything
        /// this might need to be changed in the future to enforce *const access
        ///
        /// This function takes an allocator but it is called in the
        /// hot loop, allocations should be as conservative as possible
        pub fn syncWorld(
            self: *@This(),
            a: std.mem.Allocator,
            world: *World,
        ) std.mem.Allocator.Error!void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag))) |*f| try f.syncWorld(a, world);
            }
        }

        pub fn initComputePipelines(
            self: *@This(),
            device: vk.Device,
            resources: core.resources.Manager,
            alloc_cbs: ?*vk.AllocationCallbacks,
        ) void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag))) |*f| f.initComputePipelines(device, resources, alloc_cbs);
            }
        }

        pub fn recordComputeCommands(
            self: @This(),
            allocated_resources: core.resources.Manager.AllocatedData,
            swapchain: core.engine.Renderer.Swapchain,
            cmd: vk.CommandBuffer,
            frame_idx: u32,
            swapchain_image_idx: u32,
        ) void {
            inline for (ALL_TAGS) |tag| {
                if (@hasDecl(SYSTEM_TYPES.get(tag), @src().fn_name))
                    if (@field(self.plexe, @tagName(tag))) |*f| f.recordComputeCommands(
                        allocated_resources,
                        swapchain,
                        cmd,
                        frame_idx,
                        swapchain_image_idx,
                    );
            }
        }
    };

    return Manager;
}

pub fn InternalSystems(
    GameWorld: type,
) type {
    return struct {
        pub const EntityPicking = struct {
            pub const Source = union(enum) {
                none,
                mouse,
                point: core.lib.math.Vec2,
                entity: u32, // entity whose screen position to sample
            };

            source: Source = .mouse,
            pixel_scale: f32 = 1.0,
            was_down: bool = false,

            const PICKER_MESH_NAME = "picker_mesh";

            pub fn init(
                a: std.mem.Allocator,
                resources: *core.resources.Manager,
            ) std.mem.Allocator.Error!@This() {
                const quad_size = 0.002;
                const quad = core.lib.mesh.Mesh2D.ndcQuad(a, quad_size, quad_size) catch @panic("failed to create picker quad");
                defer quad.deinit(a);

                try resources.meshes2D.appendMesh(
                    a,
                    PICKER_MESH_NAME,
                    quad,
                );

                return .{};
            }

            pub fn initEntities(
                self: *@This(),
                world: *GameWorld,
                resources: *const core.resources.Manager,
            ) std.mem.Allocator.Error!void {
                var center_screen_picker = try world.entities.register(null);
                center_screen_picker.addComponent(.mesh2D, core.engine.world.MaterialMesh2D.fromNames(resources, .{
                    .material = "debug.white",
                    .mesh = PICKER_MESH_NAME,
                }));

                const center = core.lib.math.Vec2.make(
                    0.5,
                    0.5,
                );

                center_screen_picker.addComponent(
                    .screen_transform,
                    core.engine.world.ScreenTransform{ .coords = center },
                );
                self.source = .{ .entity = center_screen_picker.identifier.* };
            }

            pub fn drawImgui(self: *@This(), _: *GameWorld, ctx: DrawImguiContext) void {
                var open = true;
                const shown = core.clibs.imgui.Begin("Entity Picking", &open, core.clibs.imgui.WINDOW_ALWAYS_AUTO_RESIZE);
                defer core.clibs.imgui.End();
                if (!shown) return;

                core.clibs.imgui.Text("Source: %s", @tagName(self.source).ptr);

                const geom = ctx.renderer.geometry orelse return;
                if (geom.entity_picker) |en| {
                    core.clibs.imgui.Text(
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
                } else core.clibs.imgui.Text("No entity");
            }

            pub fn update(
                self: *@This(),
                gw: *GameWorld,
                ctx: UpdateContext,
            ) void {
                const geom = if (ctx.renderer.geometry) |*g| g else return;

                // 1. resolve the source to a framebuffer pixel
                const point: ?core.lib.math.Vec2 = switch (self.source) {
                    .none => null,
                    .mouse => ctx.input.mouse.coords.mul(self.pixel_scale),
                    .point => |p| p,
                    .entity => |id| blk: {
                        var ent = gw.entityHandle(id) catch @panic("Pick entity doesn't exist?");
                        const tx: *core.engine.world.ScreenTransform = (ent.accessComponentPtr(.screen_transform) catch @panic("Pick entity doesn't have screen transform?")).screen_transform;

                        const ext = ctx.renderer.swapchain.extent;
                        const w: f32 = @floatFromInt(ext.width);
                        const h: f32 = @floatFromInt(ext.height);

                        break :blk core.lib.math.Vec2.make(
                            tx.coords.x * w,
                            (1.0 - tx.coords.y) * h, // coords.y = 0 is the screen bottom; SV_Position is top-down
                        );
                    },
                };
                geom.setPickPoint(point);

                const down = ctx.input.mouse.clicked.contains(.left);
                defer self.was_down = down;
                if (!down
                // or self.was_down
                ) return;

                const picker = geom.entity_picker orelse return;
                const entity = gw.entityHandle(picker.entity) catch return;
                const body: *core.engine.world.RigidBody =
                    (entity.accessComponentPtr(.rigid_body) catch return).rigid_body;

                const dir = picker.normal.mul(-1.0);
                const impulse = core.bindings.box3d_usage.fromCoreVec3(dir.mul(5000.0));
                core.clibs.box3d.Body_ApplyLinearImpulse(
                    body.id,
                    impulse,
                    core.bindings.box3d_usage.fromCoreVec3(picker.position),
                    true,
                );
            }
        };
    };
}

inline fn fnEql(a: std.lang.Type.Fn, b: std.lang.Type.Fn) bool {
    if (!std.meta.eql(a.attrs.@"callconv", b.attrs.@"callconv")) return false;
    if (a.is_generic != b.is_generic) return false;
    if (a.attrs.varargs != b.attrs.varargs) return false;
    if (a.return_type != b.return_type) return false;
    if (a.param_attrs.len != b.param_attrs.len) return false;
    if (a.param_types.len != b.param_types.len) return false;
    if (a.is_generic != b.is_generic) return false;

    for (a.param_attrs, b.param_attrs) |pa, pb| {
        if (pa.@"noalias" != pb.@"noalias") return false;
    }

    for (a.param_types, b.param_types) |at, bt| {
        if (at != bt) return false;
    }
    return true;
}

fn formatFnSig(comptime fn_info: std.lang.Type.Fn) []const u8 {
    comptime var params_str: []const u8 = "";
    inline for (fn_info.param_types, 0..) |ptype, i| {
        const type_name = if (ptype) |T| @typeName(T) else "anytype";
        params_str = params_str ++ (if (i == 0) "" else ", ") ++ type_name;
    }

    const return_name = if (fn_info.return_type) |R| @typeName(R) else "void";

    return std.fmt.comptimePrint("fn ({s}) {s}", .{ params_str, return_name });
}

fn shortTypeName(comptime full: []const u8) []const u8 {
    var it = std.mem.splitBackwardsScalar(u8, full, '.');
    return it.first();
}

/// Replaces params[0] (the `self` receiver) with an `anytype`-shaped
/// param, so signatures from different concrete system types can be
/// compared for equality without the receiver type getting in the way.
inline fn normalizeSelf(fn_info: std.lang.Type.Fn) std.lang.Type.Fn {
    var info = fn_info;
    if (info.param_attrs.len == 0) return info;

    const normalized_first: std.lang.Type.Fn.ParamAttributes = .{
        .@"noalias" = info.param_attrs[0].@"noalias",
    };

    const new_params = [_]std.lang.Type.Fn.ParamAttributes{normalized_first} ++ info.param_attrs[1..];
    const new_types = [_]?type{null} ++ info.param_types[1..];
    info.param_attrs = new_params;
    info.param_types = new_types;
    info.is_generic = true;
    return info;
}

/// completely removes the `self` argument from function type
/// this is for the register and update sets functions which don't actually
/// need access to self for each system, but does need access to self in the manager
inline fn removeSelf(fn_info: std.lang.Type.Fn) std.lang.Type.Fn {
    var info = fn_info;
    if (info.param_attrs.len == 0) return info;

    info.param_attrs = info.param_attrs[1..];
    info.param_types = info.param_types[1..];
    return info;
}
