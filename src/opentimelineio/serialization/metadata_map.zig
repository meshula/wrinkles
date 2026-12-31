//! A document's metadata map, shared by the TLA and TLB codecs.
//!
//! Files store the metadata of every clip and marker once, under its
//! content hash key (`json_metadata.hash_key`), in the document root's
//! metadata map; clips and markers refer to it by key.  The map also holds
//! the root timeline's / collection's own entries, under their own keys:
//! on read, the entries that nothing refers to are the root's own.

const std = @import("std");

const json_metadata = @import("../json_metadata.zig");

/// The root's own metadata entries (a non-empty object), or null.
pub fn own_entries(
    maybe_json: ?std.json.Value,
) ?std.json.ObjectMap
{
    const json = maybe_json orelse return null;
    return switch (json) {
        .object => |obj| if (obj.count() > 0) obj else null,
        else => null,
    };
}

/// Builds a document's metadata map while it is written.  Keys and values
/// are borrowed from the document or allocated with `scratch`.
pub const Collector = struct {
    scratch: std.mem.Allocator,
    map: std.json.ObjectMap = .empty,

    /// Store `json` under its content hash (once); return the key.
    pub fn add(
        self: *Collector,
        json: std.json.Value,
    ) error{OutOfMemory}![]const u8
    {
        const key = json_metadata.hash_key(json);
        const entry = try self.map.getOrPut(self.scratch, &key);
        if (!entry.found_existing)
        {
            entry.key_ptr.* = try self.scratch.dupe(u8, &key);
            entry.value_ptr.* = json;
        }
        return entry.key_ptr.*;
    }

    /// Add the root's own entries under their own keys (an entry whose key
    /// is already in the map is already there).
    pub fn add_own(
        self: *Collector,
        maybe_json: ?std.json.Value,
    ) error{OutOfMemory}!void
    {
        const obj = own_entries(maybe_json) orelse return;
        var iter = obj.iterator();
        while (iter.next())
            |entry|
        {
            const slot = try self.map.getOrPut(self.scratch, entry.key_ptr.*);
            if (!slot.found_existing)
            {
                slot.value_ptr.* = entry.value_ptr.*;
            }
        }
    }

    /// The map, or null if it is empty.
    pub fn result(
        self: Collector,
    ) ?std.json.ObjectMap
    {
        return (
            if (self.map.count() > 0) self.map
            else null
        );
    }
};

pub const ResolveError = error{
    OutOfMemory,
    UnknownMetadataHash,
    ConflictingClipMetadata,
};

/// Resolves clip and marker metadata against a document's map while it is
/// read, and recovers the root's own entries afterwards.
///
/// The map and everything it hands out are allocated with `allocator` (the
/// caller's): the first clip or marker that refers to an entry takes it
/// over, later ones get a copy, and the entries nothing refers to become
/// the root's own (`take_unreferenced`).  Until then, `deinit` frees what
/// has not been handed out (for error paths).
pub const Resolver = struct {
    /// Allocates the map's values and the copies handed out.
    allocator: std.mem.Allocator,
    /// For bookkeeping only.
    scratch: std.mem.Allocator,
    /// The document's metadata map, once it has been read.
    maybe_map: ?std.json.ObjectMap = null,
    /// Keys of the map entries already handed out.
    taken: std.StringHashMapUnmanaged(void) = .empty,

    /// The metadata of a clip or marker, owned by the caller:
    /// `maybe_inline`, or the entry of `maybe_hash` in the map.  Both at
    /// once is `error.ConflictingClipMetadata`; a key missing from the map
    /// is `error.UnknownMetadataHash`.
    pub fn resolve(
        self: *Resolver,
        maybe_hash: ?[]const u8,
        maybe_inline: ?std.json.Value,
    ) ResolveError!?std.json.Value
    {
        if (
            maybe_hash != null
            and maybe_inline != null
        )
        {
            return error.ConflictingClipMetadata;
        }
        if (maybe_inline)
            |value|
        {
            return value;
        }
        const hash = maybe_hash orelse return null;
        const map = self.maybe_map orelse return error.UnknownMetadataHash;
        const entry = (
            map.getEntry(hash)
            orelse {
                return error.UnknownMetadataHash;
            }
        );
        const slot = try self.taken.getOrPut(self.scratch, entry.key_ptr.*);
        if (slot.found_existing)
        {
            // taken by an earlier reference, which still holds it
            return try json_metadata.clone(self.allocator, entry.value_ptr.*);
        }
        return entry.value_ptr.*;
    }

    /// The map's entries that nothing refers to (the root's own metadata),
    /// owned by the caller, or null.  Frees the rest of the map, so call it
    /// once, after every clip and marker has been resolved.
    pub fn take_unreferenced(
        self: *Resolver,
    ) error{OutOfMemory}!?std.json.Value
    {
        var map = self.maybe_map orelse return null;
        var own: std.json.ObjectMap = .empty;
        try own.ensureTotalCapacity(
            self.allocator,
            map.count() - self.taken.count(),
        );

        var iter = map.iterator();
        while (iter.next())
            |entry|
        {
            if (self.taken.contains(entry.key_ptr.*))
            {
                self.allocator.free(entry.key_ptr.*);
            }
            else
            {
                own.putAssumeCapacity(entry.key_ptr.*, entry.value_ptr.*);
            }
        }
        map.deinit(self.allocator);
        self.maybe_map = null;

        if (own.count() == 0)
        {
            own.deinit(self.allocator);
            return null;
        }
        return .{ .object = own };
    }

    /// Free the map's entries that have not been handed out (for when
    /// reading fails).
    pub fn deinit(
        self: *Resolver,
    ) void
    {
        var map = self.maybe_map orelse return;
        var iter = map.iterator();
        while (iter.next())
            |entry|
        {
            if (!self.taken.contains(entry.key_ptr.*))
            {
                json_metadata.deinit(self.allocator, entry.value_ptr.*);
            }
            self.allocator.free(entry.key_ptr.*);
        }
        map.deinit(self.allocator);
        self.maybe_map = null;
    }
};

/// The 64-bit hash of a content key (16 hex characters), as stored in
/// binary files; null if `key` is not a content key.
pub fn key_to_hash(
    key: []const u8,
) ?u64
{
    if (key.len != 16)
    {
        return null;
    }
    return std.fmt.parseInt(u64, key, 16) catch null;
}

/// The content key of a 64-bit hash (the inverse of `key_to_hash`).
pub fn hash_to_key(
    hash: u64,
) [16]u8
{
    var result: [16]u8 = undefined;
    _ = std.fmt.bufPrint(&result, "{x:0>16}", .{hash}) catch unreachable;
    return result;
}

test "metadata_map: collect, resolve and recover the root's own entries"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const scratch = arena.allocator();
    const allocator = std.testing.allocator;

    const clip_meta = try std.json.parseFromSliceLeaky(
        std.json.Value,
        scratch,
        "{\"scene\": 1}",
        .{},
    );
    const own = try std.json.parseFromSliceLeaky(
        std.json.Value,
        scratch,
        "{\"own\": true}",
        .{},
    );

    var collector: Collector = .{ .scratch = scratch };
    const key = try collector.add(clip_meta);
    try std.testing.expectEqualStrings(key, try collector.add(clip_meta));
    try collector.add_own(own);
    try std.testing.expectEqual(2, collector.result().?.count());

    // the map as a reader would own it
    const owned_map = (
        try json_metadata.clone(
            allocator,
            .{ .object = collector.result().? },
        )
    ).object;

    var resolver: Resolver = .{
        .allocator = allocator,
        .scratch = scratch,
        .maybe_map = owned_map,
    };
    // the first reference takes the entry, the second gets a copy
    const first = (try resolver.resolve(key, null)).?;
    defer json_metadata.deinit(allocator, first);
    const second = (try resolver.resolve(key, null)).?;
    defer json_metadata.deinit(allocator, second);
    try std.testing.expectEqual(1, second.object.get("scene").?.integer);

    try std.testing.expectError(
        error.ConflictingClipMetadata,
        resolver.resolve(key, clip_meta),
    );
    try std.testing.expectError(
        error.UnknownMetadataHash,
        resolver.resolve("0000000000000000", null),
    );

    const remaining = (try resolver.take_unreferenced()).?;
    defer json_metadata.deinit(allocator, remaining);
    try std.testing.expectEqual(1, remaining.object.count());
    try std.testing.expect(remaining.object.get("own") != null);

    try std.testing.expectEqualStrings(
        key,
        &hash_to_key(key_to_hash(key).?),
    );
    try std.testing.expectEqual(null, key_to_hash("own"));
}

test "metadata_map: deinit frees what was not handed out"
{
    const allocator = std.testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();

    const source = try std.json.parseFromSliceLeaky(
        std.json.Value,
        arena.allocator(),
        "{\"a\": {\"x\": [1]}, \"b\": \"s\"}",
        .{},
    );
    var resolver: Resolver = .{
        .allocator = allocator,
        .scratch = arena.allocator(),
        .maybe_map = (try json_metadata.clone(allocator, source)).object,
    };
    const taken = (try resolver.resolve("a", null)).?;
    defer json_metadata.deinit(allocator, taken);
    resolver.deinit();
}
