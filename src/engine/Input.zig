const std = @import("std");
const log = std.log.scoped(.Input);
const core = @import("../root.zig");
const sdl = core.clibs.sdl;
const imgui = core.clibs.imgui;
const sdl_usage = core.bindings.sdl_usage;
const math_mod = core.lib.math;

quit: bool = false,
keys: std.EnumSet(KeyCode) = .empty,
mouse: Mouse = .{},

const Mouse = struct {
    scroll: f32 = 0.0,
    delta: math_mod.Vec2 = .ZERO,
    coords: math_mod.Vec2 = .ZERO,
    clicked: std.EnumSet(Button) = .empty,

    /// https://www.libsdl.org/release/SDL-1.2.15/docs/html/sdlmousebuttonevent.html
    const Button = enum(u8) { left = 1, middle = 2, right = 3 };
    pub fn update(self: *@This(), event: sdl.Event) void {
        switch (sdl_usage.Event.from(event) catch return) {
            .MouseButtonUp,
            .MouseButtonDown,
            => {
                const button: Button = @fromBackingInt(@intCast(event.button.button));
                if (event.type == sdl.EVENT_MOUSE_BUTTON_UP) {
                    self.clicked.remove(button);
                } else if (event.type == sdl.EVENT_MOUSE_BUTTON_UP) {
                    self.clicked.insert(button);
                }
            },
            .MouseWheel => {
                if (!imgui.GetIO().*.WantCaptureMouse) {
                    self.scroll += event.wheel.y;
                }
            },
            .MouseMotion => {
                self.delta.x += event.motion.xrel;
                self.delta.y += event.motion.yrel;
                self.coords.x = event.motion.x;
                self.coords.y = event.motion.y;
            },

            else => {},
        }
    }
};

/// because sdl_usage.KeyCode uses non contiguous sdl consts to describe it's variants' values
/// we create an intermediary enum from that to avoid recursive issues using EnumSet
const KeyCode = std.meta.FieldEnum(sdl_usage.KeyCode);

pub fn isDown(self: @This(), key: sdl_usage.KeyCode) bool {
    return self.keys.contains(std.meta.stringToEnum(KeyCode, @tagName(key)).?);
}

pub fn update(self: *@This(), event: sdl.Event) void {
    self.mouse.update(event);
    switch (sdl_usage.Event.from(event) catch return) {
        .Quit => self.quit = true,
        .KeyDown => {
            const key = std.enums.fromInt(sdl_usage.KeyCode, event.key.key) orelse return;
            const code =
                std.meta.stringToEnum(KeyCode, @tagName(key)).?;
            self.keys.insert(code);
        },
        .KeyUp => {
            const key = std.enums.fromInt(sdl_usage.KeyCode, event.key.key) orelse return;
            const code =
                std.meta.stringToEnum(KeyCode, @tagName(key)).?;
            self.keys.remove(code);
        },

        else => {},
    }
}
