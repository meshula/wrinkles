//! Schema trees for serialization tests: samples that use every type,
//! field and union variant the file formats can store, at non-default
//! values (so none is omitted when written).  Test-only.

const std = @import("std");

const opentime = @import("opentime");
const sampling = @import("sampling");
const curve = @import("curve");
const topology = @import("topology");

const schema = @import("../schema.zig");

const versioning = @import("versioning.zig");
const format_m = @import("format.zig");

const Timeline = schema.Timeline;
const Collection = schema.Collection;
const Clip = schema.Clip;
const MediaReference = schema.MediaReference;
const Marker = schema.Marker;
const Stack = schema.Stack;
const Handle = schema.references.CompositionItemHandle;

/// Build a test interval from two floating-point coordinates.
pub fn test_interval(
    start: f64,
    end: f64,
) opentime.ContinuousInterval
{
    return .init(.{ .start = start, .end = end });
}

/// Parse a JSON fixture with the supplied allocator. Strings may borrow from
/// text.
pub fn test_json(
    allocator: std.mem.Allocator,
    text: []const u8,
) !std.json.Value
{
    return try std.json.parseFromSliceLeaky(
        std.json.Value,
        allocator,
        text,
        .{},
    );
}

/// Test helper: a handle to a heap copy of `value`.
pub fn test_handle(
    allocator: std.mem.Allocator,
    value: anytype,
) !Handle
{
    const ptr = try allocator.create(@TypeOf(value));
    ptr.* = value;
    return .init(ptr);
}

/// A timeline that uses every type, field and union variant the format can
/// write, at non-default values (so none is omitted).  Allocate with an
/// arena.
pub fn coverage_timeline(
    allocator: std.mem.Allocator,
) !*Timeline
{
    const markers = try allocator.dupe(
        Marker,
        &.{
            .{
                .name = "m",
                .marked_range = test_interval(0, 1),
                .color = .blue,
                .comment = "note",
                .maybe_metadata_json = try test_json(
                    allocator,
                    "{\"marker\": 1}",
                ),
            },
        },
    );
    const rate_24: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Integer = 24 },
        .start_index = 1,
    };
    const rate_ntsc: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Rational = .{ .num = 24000, .den = 1001 } },
    };
    const clip_metadata = try test_json(allocator, "{\"scene\": \"001\"}");

    // one clip per media data reference / domain variant
    const media_variants = [_]MediaReference{
        .{
            .data_reference = .{ .uri = .{ .target_uri = "file:///a.mov" } },
            .maybe_bounds_s = test_interval(0, 10),
            .domain = .picture,
            .maybe_discrete_partition = rate_24,
            .interpolating = .snap,
        },
        .{
            .data_reference = .{
                .signal = .{
                    .signal_generator = .{
                        .frequency_hz = 440,
                        .amplitude = 0.5,
                        .duration_s = .init(2),
                        .signal = .sine,
                    },
                },
            },
            .maybe_bounds_s = test_interval(0, 2),
            .domain = .audio,
            .maybe_discrete_partition = rate_24,
            .bounds_write_policy = .continuous,
        },
        .{
            .data_reference = .{
                .signal = .{
                    .signal_generator = .{
                        .frequency_hz = 1,
                        .duration_s = .init(1),
                        .signal = .ramp,
                    },
                },
            },
            .maybe_bounds_s = null,
            .domain = .time,
        },
        .{
            .data_reference = .{
                .image_sequence = .{
                    .target_url_base = "file:///seq/",
                    .name_prefix = "shot.",
                    .name_suffix = ".exr",
                    .frame_zero_padding = 4,
                    .missing_frame_policy = .hold,
                },
            },
            .maybe_bounds_s = null,
            .domain = .metadata,
        },
        .{
            .data_reference = .null,
            .maybe_bounds_s = null,
            .domain = .{ .other = "custom" },
        },
    };

    var children: std.ArrayList(Handle) = .empty;
    for (media_variants, 0..)
        |media, i|
    {
        try children.append(
            allocator,
            try test_handle(
                allocator,
                Clip{
                    .name = "clip",
                    .maybe_bounds_s = test_interval(0, 1),
                    .bounds_write_policy = (
                        if (i == 0) .discrete else .automatic
                    ),
                    .media = media,
                    // two clips share metadata: stored once
                    .maybe_metadata_json = (
                        if (i < 2) clip_metadata else null
                    ),
                    .markers = markers,
                },
            ),
        );
    }

    try children.append(
        allocator,
        try test_handle(
            allocator,
            schema.Gap{
                .name = "gap",
                .bounds_s = test_interval(0, std.math.inf(f64)),
                .markers = markers,
            },
        ),
    );

    const mappings = [_]topology.Mapping{
        (
            topology.MappingAffine{
                .input_bounds_val = test_interval(0, 1),
                .input_to_output_xform = .{
                    .offset = .init(0.5),
                    .scale = .init(2),
                },
            }
        ).mapping(),
        (
            topology.MappingCurveLinearMonotonic{
                .input_to_output_curve = .{
                    .knots = try allocator.dupe(
                        curve.ControlPoint,
                        &.{
                            .init(.{ .in = 1, .out = 3 }),
                            .init(.{ .in = 2, .out = 4 }),
                        },
                    ),
                },
            }
        ).mapping(),
        (
            topology.MappingEmpty{
                .defined_range = test_interval(2, 3),
            }
        ).mapping(),
    };
    try children.append(
        allocator,
        try test_handle(
            allocator,
            schema.Warp{
                .name = "warp",
                .child = children.items[0],
                .transform = .{
                    .mappings = try allocator.dupe(
                        topology.Mapping,
                        &mappings,
                    ),
                },
            },
        ),
    );

    try children.append(
        allocator,
        try test_handle(
            allocator,
            schema.Transition{
                .name = "transition",
                .container = .{
                    .name = "transition container",
                    .maybe_bounds_s = test_interval(0, 1),
                    .children = try allocator.dupe(
                        Handle,
                        children.items[0..1],
                    ),
                    .markers = markers,
                },
                .kind = "dissolve",
                .maybe_bounds_s = test_interval(0, 1),
            },
        ),
    );

    const track = try test_handle(
        allocator,
        schema.Track{
            .name = "track",
            .maybe_bounds_s = test_interval(0, 100),
            .children = children.items,
            .markers = markers,
        },
    );
    const stack = try test_handle(
        allocator,
        Stack{
            .name = "stack",
            .maybe_bounds_s = test_interval(0, 50),
            .children = try allocator.dupe(Handle, &.{track}),
            .markers = markers,
        },
    );

    const result = try allocator.create(Timeline);
    result.* = .{
        .name = "coverage",
        .tracks = .{
            .name = "top",
            .maybe_bounds_s = test_interval(0, 25),
            .children = try allocator.dupe(Handle, &.{stack}),
            .markers = markers,
        },
        .discrete_space_partitions = .{
            .presentation = .{
                .maybe_picture = rate_ntsc,
                .maybe_audio = rate_24,
            },
        },
        .markers = markers,
        .maybe_metadata_map = try test_json(
            allocator,
            "{\"own\": {\"k\": 1}}",
        ),
    };
    return result;
}

/// A collection holding one item of every kind.  Allocate with an arena.
pub fn coverage_collection(
    allocator: std.mem.Allocator,
) !*Collection
{
    const tl = try coverage_timeline(allocator);
    const stack = tl.tracks.children[0];
    const track = stack.stack.children[0];

    var items: std.ArrayList(Handle) = .empty;
    try items.append(allocator, .init(tl));
    try items.append(allocator, stack);
    try items.append(allocator, track);
    for (track.track.children[4..])
        |child|
    {
        try items.append(allocator, child);
    }

    const result = try allocator.create(Collection);
    result.* = .{
        .name = "coverage",
        .description = "every collection item kind",
        .children = items.items,
        .maybe_metadata_json = try test_json(
            allocator,
            "{\"collection\": true}",
        ),
    };
    return result;
}

/// A compact collection for exhaustive byte-damage testing: holds one item
/// of every handle kind (including a nested collection) with non-default
/// fields, nested timeline metadata, shared clip metadata, and every JSON
/// metadata value kind, without duplicating `coverage_timeline`'s full
/// track across multiple children.  Allocate with an arena.
pub fn damage_collection(
    allocator: std.mem.Allocator,
) !*Collection
{
    const rich_json = "{\"arr\":[1.5,false,null]}";
    const clip_meta = try test_json(
        allocator,
        "{\"scene\":\"001\",\"v\":[1.5,false,null]}",
    );
    const marker_meta = try test_json(allocator, "{\"marker\": 1}");
    const markers = try allocator.dupe(
        Marker,
        &.{
            .{
                .name = "m",
                .marked_range = test_interval(0, 1),
                .color = .blue,
                .comment = "note",
                .maybe_metadata_json = marker_meta,
            },
        },
    );
    const rate_24: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Integer = 24 },
        .start_index = 1,
    };
    const rate_ntsc: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = .{ .Rational = .{ .num = 24000, .den = 1001 } },
    };
    const clip_a = try test_handle(
        allocator,
        Clip{
            .name = "a",
            .maybe_bounds_s = test_interval(0, 1),
            .media = .null_picture,
            .maybe_metadata_json = clip_meta,
            .markers = markers,
        },
    );
    const clip_shared = try test_handle(
        allocator,
        Clip{
            .name = "b",
            .media = .null_picture,
            .maybe_metadata_json = clip_meta,
        },
    );
    const gap = try test_handle(
        allocator,
        schema.Gap{
            .name = "g",
            .bounds_s = test_interval(0, std.math.inf(f64)),
            .markers = markers,
        },
    );
    const warp = try test_handle(
        allocator,
        schema.Warp{
            .name = "w",
            .child = clip_shared,
            .transform = .{
                .mappings = try allocator.dupe(
                    topology.Mapping,
                    &.{
                        (
                            topology.MappingAffine{
                                .input_bounds_val = test_interval(0, 1),
                                .input_to_output_xform = .{
                                    .offset = .init(0.5),
                                    .scale = .init(2),
                                },
                            }
                        ).mapping(),
                    },
                ),
            },
        },
    );
    const transition = try test_handle(
        allocator,
        schema.Transition{
            .name = "tr",
            .container = .{
                .name = "tc",
                .maybe_bounds_s = test_interval(0, 1),
                .children = try allocator.dupe(Handle, &.{clip_shared}),
                .markers = markers,
            },
            .kind = "dissolve",
            .maybe_bounds_s = test_interval(0, 1),
        },
    );
    const track = try test_handle(
        allocator,
        schema.Track{
            .name = "t",
            .maybe_bounds_s = test_interval(0, 100),
            .children = try allocator.dupe(Handle, &.{clip_shared}),
            .markers = markers,
        },
    );
    const stack = try test_handle(
        allocator,
        Stack{
            .name = "s",
            .maybe_bounds_s = test_interval(0, 50),
            .children = try allocator.dupe(Handle, &.{}),
            .markers = markers,
        },
    );
    const tl = try allocator.create(Timeline);
    tl.* = .{
        .name = "tl",
        .tracks = .{
            .name = "top",
            .maybe_bounds_s = test_interval(0, 25),
            .children = try allocator.dupe(Handle, &.{}),
            .markers = markers,
        },
        .discrete_space_partitions = .{
            .presentation = .{
                .maybe_picture = rate_ntsc,
                .maybe_audio = rate_24,
            },
        },
        .markers = markers,
        .maybe_metadata_map = try test_json(
            allocator,
            "{\"own\": {\"k\": 1}}",
        ),
    };
    const nested_collection = try test_handle(
        allocator,
        Collection{
            .name = "sub",
            .description = "nested",
            .children = try allocator.dupe(Handle, &.{}),
            .maybe_metadata_json = try test_json(allocator, rich_json),
        },
    );
    const items = try allocator.dupe(
        Handle,
        &.{
            .init(tl),
            stack,
            track,
            clip_a,
            gap,
            warp,
            transition,
            nested_collection,
        },
    );

    const result = try allocator.create(Collection);
    result.* = .{
        .name = "damage",
        .description = "one per kind",
        .children = items,
        .maybe_metadata_json = try test_json(
            allocator,
            "{\"collection\": true}",
        ),
    };
    return result;
}

/// Test helper: encode `content` (a `*Timeline` / `*Collection`) with a codec
/// namespace (`ascii.TimelineCodec`, ...) into an owned buffer.
pub fn encode(
    comptime Codec: type,
    allocator: std.mem.Allocator,
    content: anytype,
    metadata_mode: format_m.WriteOptions.MetadataMode,
) ![]u8
{
    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    try Codec.write(
        allocator,
        .{
            .schema_version = versioning.CURRENT_SCHEMA_VERSION,
            .content = content,
        },
        &out.writer,
        .{ .metadata_mode = metadata_mode },
    );
    return try out.toOwnedSlice();
}

/// The content type (`*Timeline` or `*Collection`) a codec namespace reads.
pub fn CodecContent(
    comptime Codec: type,
) type
{
    const ret = @typeInfo(@TypeOf(Codec.read)).@"fn".return_type.?;
    return @FieldType(@typeInfo(ret).error_union.payload, "content");
}

/// Test helper: decode `bytes` with a codec namespace.
pub fn decode_with(
    comptime Codec: type,
    allocator: std.mem.Allocator,
    bytes: []const u8,
    options: format_m.ReadOptions,
) !CodecContent(Codec)
{
    var reader: std.Io.Reader = .fixed(bytes);
    return (try Codec.read(allocator, &reader, options)).content;
}
