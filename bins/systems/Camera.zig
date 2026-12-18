const std = @import("std");
const engine = @import("engine");
const shared = @import("../shared.zig");
const log = std.log.scoped(.Camera);
const vk = engine.clibs.vk;
const imgui = engine.clibs.imgui;
const Vec3 = engine.lib.math.Vec3;
const Vec4 = engine.lib.math.Vec4;
const Mat4 = engine.lib.math.Mat4;

screen_extent: vk.Extent2D,
main_camera_entity: ?u32 = null,
gpu_camera: ?GPUData = null,

pub const GPUData = struct {
    view: Mat4,
    proj: Mat4,
};

const N = engine.engine.Engine.MAX_FRAMES_IN_FLIGHT;

pub const CAMERA_BUFFER_NAMES = blk: {
    var n: [N][]const u8 = undefined;
    for (&n, 0..) |*s, i| s.* = std.fmt.comptimePrint("camera{d}", .{i});
    break :blk n;
};
pub const CAMERA_SET_NAMES = blk: {
    var n: [N][]const u8 = undefined;
    for (&n, 0..) |*s, i| s.* = std.fmt.comptimePrint("camera_set{d}", .{i});
    break :blk n;
};

// pub const CAMERA_SET_NAME = "camera_set";
// pub const CAMERA_RESOURCE_NAME = "camera";

pub fn init(
    a: std.mem.Allocator,
    resources: *engine.resources.Manager,
    swapchain_extent: vk.Extent2D,
) std.mem.Allocator.Error!@This() {
    inline for (CAMERA_BUFFER_NAMES) |name| {
        try resources.mapped_buffers.creates.put(a, name, .{
            .alloc_size = @sizeOf(GPUData),
            .buffer_usage = vk.BUFFER_USAGE_UNIFORM_BUFFER_BIT,
            .mem_usage = engine.clibs.vma.MEMORY_USAGE_CPU_TO_GPU,
            .flags = 0,
        });
    }

    return .{
        .screen_extent = swapchain_extent,
    };
}

pub fn initEntities(
    self: *@This(),
    world: *shared.GameWorld,
    _: *const engine.resources.Manager,
) std.mem.Allocator.Error!void {
    const camera = Controller{
        .screen_extent = self.screen_extent,
    };
    const start_pos =
        engine.lib.math.Vec3.ONE.mul(4.0);

    const transform = engine.engine.world.WorldTransform{
        .position = start_pos,
        .rotation = .lookAt(start_pos, .ZERO),
    };

    var ent = try world.entities.register("main_camera");
    ent.addComponent(.camera, camera);
    ent.addComponent(.world_transform, transform);

    self.main_camera_entity = ent.identifier.*;
    self.gpu_camera = camera.gpuData(&transform);
}

pub fn registerSets(
    a: std.mem.Allocator,
    device: vk.Device,
    resources: *engine.resources.Manager,
    alloc_cbs: ?*vk.AllocationCallbacks,
) std.mem.Allocator.Error!void {
    inline for (CAMERA_SET_NAMES, CAMERA_BUFFER_NAMES) |set_name, buf_name| {
        try resources.mapped_buffers.createAndRegisterBufferSetLayout(
            a,
            set_name,
            &[_]engine.resources.MappedBuffers.CreateBufferInfo{.{
                .name = buf_name,
                .descriptor_type = vk.DESCRIPTOR_TYPE_UNIFORM_BUFFER,
                .binding = 0,
                .stage_flags = vk.SHADER_STAGE_VERTEX_BIT | vk.SHADER_STAGE_COMPUTE_BIT | vk.SHADER_STAGE_FRAGMENT_BIT,
            }},
            device,
            alloc_cbs,
        );
    }
}

pub fn updateSets(
    device: vk.Device,
    allocated_resources: *engine.resources.Manager.AllocatedData,
) void {
    inline for (CAMERA_SET_NAMES) |name|
        allocated_resources.mapped_buffers.updateBufferSet(device, name);
}

pub fn syncResources(
    self: *@This(),
    alloc_resources: engine.resources.Manager.AllocatedData,
    frame_idx: usize,
) void {
    const dst: *GPUData = @ptrCast(@alignCast(
        alloc_resources.mapped_buffers.buffers.get(CAMERA_BUFFER_NAMES[frame_idx]).?.mapped,
    ));
    dst.* = self.gpu_camera.?;
}

pub fn update(
    self: *@This(),
    world: *shared.GameWorld,
    ctx: engine.engine.systems.UpdateContext,
) void {
    var camera_ent = world.entityHandle(self.main_camera_entity.?) catch @panic("No entity??");
    var controller: *Controller = (camera_ent.accessComponentPtr(.camera) catch @panic("No camera component?")).camera;
    const trans: *engine.engine.world.WorldTransform = (camera_ent.accessComponentPtr(.world_transform) catch @panic("No transform component?")).world_transform;

    if (ctx.input.isDown(.@"/")) {
        const mode_count = std.enums.values(Controller.Mode).len;
        const current: usize = @intCast(@backingInt(controller.mode));
        controller.mode = @fromBackingInt(@intCast((current + 1) % mode_count));
    }

    switch (controller.mode) {
        .input => controller.control(&self.gpu_camera.?, trans, ctx.dt, ctx.input),
        else => {},
    }
}

pub fn drawImgui(self: *@This(), world: *shared.GameWorld, _: engine.engine.systems.DrawImguiContext) void {
    var open = true;
    const shown = imgui.Begin("Camera System", &open, engine.clibs.imgui.WINDOW_ALWAYS_AUTO_RESIZE);
    defer imgui.End();

    if (!shown) return;

    var camera_ent = world.entityHandle(self.main_camera_entity.?) catch @panic("No entity??");
    var cam: *Controller =
        (camera_ent.accessComponentPtr(.camera) catch @panic("No camera component?")).camera;
    const trans: *engine.engine.world.WorldTransform =
        (camera_ent.accessComponentPtr(.world_transform) catch @panic("No transform component?")).world_transform;

    _ = imgui.DragFloat("FOV", &cam.fov);
    _ = imgui.DragFloat("Near", &cam.near_plane);
    _ = imgui.DragFloat("Far", &cam.far_plane);

    _ = imgui.DragFloat("Move speed", &cam.movement_speed);
    _ = imgui.DragFloat("Mouse sensitivity", &cam.mouse_sensitivity);
    _ = imgui.Checkbox("Constrain pitch", &cam.constrain_pitch);

    const pos = trans.position;
    imgui.Text("Camera Pos: (%.2f, %.2f, %.2f)", pos.x, pos.y, pos.z);

    imgui.Text(@tagName(cam.mode));
    imgui.Text("Press '/' to cycle camera modes");

    var angles = Controller.Angles.fromRotation(&trans.rotation);
    _ = imgui.DragFloat("Yaw", &angles.yaw);
    _ = imgui.DragFloat("Pitch", &angles.pitch);

    const fwd = trans.rotation.forwardVec3();
    imgui.Text("Camera fwd: (%.2f, %.2f, %.2f)", fwd.x, fwd.y, fwd.z);
    const target = fwd.add(pos);
    imgui.Text("Camera target: (%.2f, %.2f, %.2f)", target.x, target.y, target.z);
}

pub const Controller = struct {
    screen_extent: vk.Extent2D,

    fov: f32 = 45.0,
    near_plane: f32 = 0.1,
    far_plane: f32 = 100.0,

    movement_speed: f32 = 10.0,
    mouse_sensitivity: f32 = 0.002,
    min_fov: f32 = 1.0,
    max_fov: f32 = 180.0,
    constrain_pitch: bool = true,
    mode: Mode = .input,

    const Mode = enum { input, fixed };

    pub const Angles = struct {
        yaw: f32,
        pitch: f32,

        pub fn fromRotation(rot: *const Vec4) Angles {
            const f = rot.forwardVec3();
            return .{
                .yaw = std.math.atan2(f.x, f.y),
                .pitch = std.math.asin(std.math.clamp(f.z, -1.0, 1.0)),
            };
        }

        fn toRotation(a: Angles) Vec4 {
            const sy = @sin(a.yaw * 0.5);
            const cy = @cos(a.yaw * 0.5);
            const sp = @sin(a.pitch * 0.5);
            const cp = @cos(a.pitch * 0.5);
            return Vec4.make(
                cy * sp,
                -sy * sp,
                -sy * cp,
                cy * cp,
            );
        }
    };
    pub const Basis = struct {
        front: Vec3,
        right: Vec3,
        up: Vec3,

        pub fn fromTransformRotation(rot: *const Vec4) Basis {
            const a = Angles.fromRotation(rot);
            const sy = @sin(a.yaw);
            const cy = @cos(a.yaw);
            const sp = @sin(a.pitch);
            const cp = @cos(a.pitch);
            return .{
                .front = Vec3.make(cp * sy, cp * cy, sp),
                .right = Vec3.make(cy, -sy, 0.0),
                .up = Vec3.make(-sp * sy, -sp * cy, cp),
            };
        }
    };

    pub const Movement = enum {
        forward,
        backward,
        left,
        right,
        up,
        down,
    };

    pub fn processKeyboard(
        self: Controller,
        transform: *engine.engine.world.WorldTransform,
        direction: Movement,
        dt: f32,
    ) void {
        const b = Basis.fromTransformRotation(&transform.rotation);
        const v = self.movement_speed * dt;
        transform.position = switch (direction) {
            .forward => transform.position.add(b.front.mul(v)),
            .backward => transform.position.sub(b.front.mul(v)),
            .right => transform.position.add(b.right.mul(v)),
            .left => transform.position.sub(b.right.mul(v)),
            .up => transform.position.add(b.up.mul(v)),
            .down => transform.position.sub(b.up.mul(v)),
        };
    }

    pub fn processMouseMovement(
        self: *Controller,
        rot: *Vec4,
        x_offset: f32,
        y_offset: f32,
    ) void {
        if (x_offset == 0 and y_offset == 0) return; // don't touch the transform when idle

        var a = Angles.fromRotation(rot);
        a.yaw += x_offset * self.mouse_sensitivity;
        a.pitch -= y_offset * self.mouse_sensitivity;
        if (self.constrain_pitch) {
            const limit = std.math.pi / 2.0 - 0.01;
            a.pitch = std.math.clamp(a.pitch, -limit, limit);
        }

        rot.* = a.toRotation();
    }

    pub fn processMouseScroll(self: *Controller, y_offset: f32) void {
        self.fov = std.math.clamp(self.fov - y_offset, self.min_fov, self.max_fov);
    }

    pub fn control(
        self: *@This(),
        gpu_data: *GPUData,
        transform: *engine.engine.world.WorldTransform,
        dt: f32,
        input: engine.engine.Input,
    ) void {
        if (input.isDown(.W)) self.processKeyboard(transform, .forward, dt);
        if (input.isDown(.S)) self.processKeyboard(transform, .backward, dt);
        if (input.isDown(.A)) self.processKeyboard(transform, .left, dt);
        if (input.isDown(.D)) self.processKeyboard(transform, .right, dt);
        self.processMouseMovement(&transform.rotation, input.mouse.delta.x, input.mouse.delta.y);
        self.processMouseScroll(input.mouse.scroll);
        gpu_data.* = self.gpuData(transform);
    }

    pub fn projectionMatrix(self: Controller) Mat4 {
        const aspect =
            @as(f32, @floatFromInt(self.screen_extent.width)) /
            @as(f32, @floatFromInt(self.screen_extent.height));
        var proj = Mat4.perspective(
            std.math.degreesToRadians(self.fov),
            aspect,
            self.near_plane,
            self.far_plane,
        );
        proj.j.y *= -1;
        return proj;
    }

    pub fn viewMatrix(transform: *const engine.engine.world.WorldTransform) Mat4 {
        const fwd = transform.rotation.forwardVec3();
        const target = Vec3{
            .x = transform.position.x + fwd.x,
            .y = transform.position.y + fwd.y,
            .z = transform.position.z + fwd.z,
        };

        return Mat4.lookAt(transform.position, target);
    }

    pub fn gpuData(self: Controller, transform: *const engine.engine.world.WorldTransform) GPUData {
        return .{
            .view = viewMatrix(transform),
            .proj = self.projectionMatrix(),
        };
    }
};
