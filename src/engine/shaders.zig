const std = @import("std");
const core = @import("../root.zig");
const zslang = @import("zslang");
const vk = core.clibs.vk;
const checkVk = core.bindings.vulkan_usage.checkVk;
const log = std.log.scoped(.shaders);

pub fn createShaderModule(
    path: [:0]const u8,
    name: [:0]const u8,
    session: zslang.GlobalSession,
    device: vk.Device,
    alloc_cbs: ?*vk.AllocationCallbacks,
) (zslang.Error || std.mem.Allocator.Error || error{FileNotFound})!vk.ShaderModule {
    if (CachedShaders.singleton == null) @panic("Called createShaderModule but CachedShaders hasn't been initialized??");

    const cached_shaders = CachedShaders.get();

    const content = cached_shaders.map.get(path) orelse {
        log.err(
            \\ Could not get shader at path: '{s}'
        , .{path});
        return error.FileNotFound;
    };

    var diag: zslang.Diagnostics = .{};
    defer diag.deinit();

    const blob = zslang.util.compileAndLinkProgramToTargetCode(cached_shaders.allocator, session, .{
        .source = content,
        .module_name = name,
        .path = path,
        .format = .spirv,
        .matrix_layout = .column_major,
    }, &diag) catch |err| {
        log.err("compile failed: {s}\ndiagnostics: {s}\n", .{ @errorName(err), diag.text() });
        return err;
    };
    defer blob.deinit();

    const spirv align(4) = blob.bytes();
    std.debug.assert(spirv.len % 4 == 0);

    const data: *const u32 = @ptrCast(@alignCast(spirv.ptr));
    const shader_module_ci = vk.ShaderModuleCreateInfo{
        .sType = vk.STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
        .codeSize = spirv.len,
        .pCode = data,
    };

    var shader_module: vk.ShaderModule = undefined;
    checkVk(vk.CreateShaderModule(device, &shader_module_ci, alloc_cbs, &shader_module)) catch |err| {
        std.log.err("Failed to create shader module with error: {s}", .{@errorName(err)});
        return null;
    };

    return shader_module;
}

pub const CachedShaders = struct {
    const FileMap = std.StringHashMapUnmanaged([:0]u8);

    allocator: std.mem.Allocator,
    map: FileMap,
    mrc: std.atomic.Value(u64),
    should_update: std.atomic.Value(bool),
    path: []const u8,

    var singleton: ?@This() = null;
    var default_required_keys: std.AutoHashMap(u64, void) = undefined;

    pub fn init(a: std.mem.Allocator, io: std.Io, path: []const u8) void {
        if (singleton == null) {
            singleton = .{
                .allocator = a,
                .map = readFiles(a, io, path) catch @panic("failed to init singleton"),
                .mrc = std.atomic.Value(u64).init(computeFolderMRC(io, path) catch @panic("failed to get mrc")),
                .should_update = std.atomic.Value(bool).init(false),
                .path = path,
            };

            const thread = std.Thread.spawn(.{}, backgroundWatcher, .{
                io,
                &singleton.?.mrc,
                &singleton.?.should_update,
                singleton.?.path,
            }) catch @panic("failed to spawn watcher thread");
            thread.detach();
        } else {
            log.warn(
                \\ Tried to initialize {s} more than once!
            , .{@typeName(@This())});
        }
    }

    pub fn deinit(a: std.mem.Allocator) void {
        var iter =
            singleton.?.map.valueIterator();

        while (iter.next()) |v| a.free(v.*);

        singleton.?.map.deinit(a);
    }

    /// Background thread function
    fn backgroundWatcher(io: std.Io, mrc_ptr: *std.atomic.Value(u64), update_ptr: *std.atomic.Value(bool), path: []const u8) void {
        while (true) {
            io.sleep(.fromSeconds(5), .real) catch @panic("Panicked while trying to sleep");
            // std.Thread.sleep(5_000_000_000); // sleep 5 seconds (nano)
            const new_mrc = computeFolderMRC(io, path) catch continue;
            if (new_mrc > mrc_ptr.load(.seq_cst)) {
                mrc_ptr.store(new_mrc, .seq_cst);
                update_ptr.store(true, .seq_cst);
            }
        }
    }

    pub fn get() @This() {
        return singleton orelse @panic("Tried to access unitialized ComponentsDirectory");
    }

    pub fn tryUpdate(io: std.Io) !void {
        if (singleton.?.should_update.swap(false, .seq_cst)) {
            singleton.?.map = readFiles(singleton.?.allocator, io, singleton.?.path) catch return error.UpdateFailed;
        }
    }

    fn computeFolderMRC(io: std.Io, path: []const u8) !u64 {
        const cwd = std.Io.Dir.cwd();
        var dir = try cwd.openDir(io, path, .{ .iterate = true });
        defer dir.close(io);
        return computeMRCIntoDir(io, dir);
    }

    fn computeMRCIntoDir(io: std.Io, dir: std.Io.Dir) !u64 {
        var latest: i96 = 0;
        var it = dir.iterate();
        while (try it.next(io)) |entry| {
            switch (entry.kind) {
                .file => {
                    const stat = try dir.statFile(io, entry.name, .{});
                    const modified: i96 = stat.mtime.nanoseconds;
                    if (modified > latest) latest = modified;
                },
                .directory => {
                    var subdir = try dir.openDir(io, entry.name, .{ .iterate = true });
                    defer subdir.close(io);
                    const sub_mrc = try computeMRCIntoDir(io, subdir);
                    if (sub_mrc > latest) latest = sub_mrc;
                },
                else => continue,
            }
        }
        return @as(u64, @intCast(latest));
    }

    fn readFilesIntoMap(a: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, map: *FileMap, parent_relative: []const u8) !void {
        var iter = dir.iterate();
        while (try iter.next(io)) |e| {
            if (e.name[0] == '.') continue;
            switch (e.kind) {
                .directory => {
                    var subdir = try dir.openDir(io, e.name, .{ .iterate = true });
                    defer subdir.close(io);
                    const subdir_relative = try std.fmt.allocPrint(a, "{s}/{s}", .{ parent_relative, e.name });
                    defer a.free(subdir_relative);
                    try readFilesIntoMap(a, io, subdir, map, subdir_relative);
                },
                .file => {
                    const file = try dir.openFile(io, e.name, .{});
                    defer file.close(io);
                    // const fullpath = try dir.realPathFileAlloc(io, e.name, a);
                    // const fullpath = try dir.realpathAlloc(a, e.name);
                    // const stat = try file.stat(io);
                    var file_reader = file.reader(io, &.{});
                    const content = try file_reader.interface.allocRemainingAlignedSentinel(a, .unlimited, .@"16", 0);

                    const relative_path = try std.fmt.allocPrint(a, "{s}/{s}", .{ parent_relative, e.name });
                    log.debug(
                        \\ adding '{s}' to shader map
                    , .{relative_path});
                    try map.put(a, relative_path, content);
                },
                else => continue,
            }
        }
    }

    fn readFiles(a: std.mem.Allocator, io: std.Io, parent_path: []const u8) !FileMap {
        const cwd = std.Io.Dir.cwd();
        var dir = try cwd.openDir(io, parent_path, .{ .iterate = true });
        defer dir.close(io);
        var map: FileMap = .empty;
        try readFilesIntoMap(a, io, dir, &map, "");
        return map;
    }
};
