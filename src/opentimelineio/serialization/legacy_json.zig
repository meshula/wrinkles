//! First-pass JSON parser that reads "appoximately" OTIO V1.
//!
//! Omits support for Effects, Transitions since that format has diverged.
//! Infers discrete partitions.
//!
//! Codec interface (see adapter.zig): `TimelineCodec.read` only (.otio is
//! read-only).  Non-timeline root objects are wrapped in a timeline, and the
//! result is schema version 0, upgraded by the adapter.

const std = @import("std");
const test_output = @import("test_output");
const expect_equal = std.testing.expectEqual;

const otio = @import("../root.zig");
const opentime = @import("opentime");
const curve = @import("curve");
const interval = opentime.interval;
const string = @import("string_stuff");
const topology = @import("topology");
const sampling = @import("sampling");
const format_m = @import("format.zig");

const ascii = @import("ascii.zig");
const versioning = @import("versioning.zig");
const json_metadata = @import("../json_metadata.zig");

const SerializableObjectTypes = enum {
    timeline,
    stack,
    track,
    clip,
    gap,
    warp,
    transition,

    const schemas: std.StaticStringMap(@This()) = .initComptime(
        .{
            .{ "Timeline", .timeline },
            .{ "Stack", .stack },
            .{ "Track", .track },
            .{ "Clip", .clip },
            .{ "Gap", .gap },
            .{ "Warp", .warp },
            .{ "Transition", .transition },
        },
    );
};

const TransformTypes = enum {
    affine_transform_1d,
    linear_curve_1d,
    bezier_curve_1d,

    const schemas: std.StaticStringMap(@This()) = .initComptime(
        .{
            .{ "AffineTransform1D", .affine_transform_1d },
            .{ "LinearCurve1D", .linear_curve_1d },
            .{ "BezierCurve1D", .bezier_curve_1d },
        },
    );
};

// Legacy JSON stores the rate as a single-key object with a capitalized tag.
fn read_partition(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) !sampling.SampleIndexGenerator
{
    const obj = maybe_object(value) orelse return error.UnexpectedToken;
    const rate = obj.get("sample_rate_hz") orelse return error.MissingField;
    const fields = maybe_object(rate) orelse return error.UnexpectedToken;
    if (fields.count() != 1)
    {
        return error.UnexpectedToken;
    }
    const options: std.json.ParseOptions = .{ .ignore_unknown_fields = true };
    var result: sampling.SampleIndexGenerator = .{
        .sample_rate_hz = if (fields.get("Integer"))
            |hz|
            .{
                .integer = try std.json.parseFromValueLeaky(
                    sampling.sample_rate_base_t,
                    allocator,
                    hz,
                    options,
                ),
            }
        else if (fields.get("Rational"))
            |hz|
            .{
                .rational = try std.json.parseFromValueLeaky(
                    sampling.URational,
                    allocator,
                    hz,
                    options,
                ),
            }
        else
            return error.UnknownField,
    };
    if (obj.get("start_index"))
        |index|
    {
        result.start_index = try std.json.parseFromValueLeaky(
            sampling.sample_index_t,
            allocator,
            index,
            options,
        );
    }
    return result;
}

fn maybe_object(
    maybe_obj: ?std.json.Value,
) ?std.json.ObjectMap
{
    if (maybe_obj)
        |obj|
    {
        if (std.meta.activeTag(obj) == .object)
        {
            return obj.object;
        }
    }

    return null;
}

fn maybe_string(
    allocator: std.mem.Allocator,
    obj: std.json.ObjectMap,
    key: []const u8,
) !?[]const u8
{
    return (
        if (_read_maybe([]const u8, obj, key))
            |s|
            try allocator.dupe(u8, s)
        else
            null
    );
}

fn maybe_object_child(
    object: std.json.Value,
    key: []const u8,
) ?std.json.ObjectMap
{
    return (
        if (maybe_object(object))
            |obj|
            maybe_object(obj.get(key)) orelse null
        else
            null
    );
}

fn maybe_range(
    object: std.json.ObjectMap,
    key: []const u8,
) ?opentime.ContinuousInterval
{
    return (
        if (maybe_object(object.get(key)))
            |range_container|
            _read_range(range_container)
        else
            null
    );
}

fn read_transform(
    allocator: std.mem.Allocator,
    obj: std.json.ObjectMap,
) !topology.Topology
{
    const schema = try read_schema(
        TransformTypes,
        obj,
    );

    switch (schema) {
        .affine_transform_1d => {
            const transform: opentime.AffineTransform1D = (
                if (obj.get("input_to_output_xform"))
                    |xform_json|
                    .{
                        .offset = (
                            if (maybe_object_child(xform_json, "offset"))
                                |offset_json|
                                read_ordinate_from_rt(offset_json) orelse .zero
                            else
                                .zero
                        ),
                        .scale = (
                            if (maybe_object_child(xform_json, "scale"))
                                |scale_json|
                                read_ordinate_from_rt(scale_json) orelse .one
                            else
                                .one
                        ),
                    }
                else
                    .identity
            );

            const range: opentime.ContinuousInterval = (
                maybe_range(obj, "input_bounds_val")
                orelse .inf_neg_to_pos
            );
            return try topology.Topology.init_affine(
                allocator,
                .{
                    .input_to_output_xform = transform,
                    .input_bounds_val = range,
                },
            );
        },
        .linear_curve_1d => {
            var buffer: std.ArrayList(curve.ControlPoint) = .empty;
            // note that mapping inits tend to duplicate lists, so this buffer
            // gets read into and then freed because memory is duplicated into
            // the newly created mappings. (for better or for worse)
            defer buffer.deinit(allocator);

            if (obj.get("knots"))
                |knots_obj|
            {
                try check_knots_schema(knots_obj.object);

                if (knots_obj.object.get("ControlPoints"))
                    |control_points|
                {
                    const arr = control_points.array;
                    for (arr.items)
                        |child|
                    {
                        // each point
                        const points: curve.ControlPoint = .{
                            .in = read_ordinate(
                                child.array.items[0],
                            ),
                            .out = read_ordinate(
                                child.array.items[1],
                            ),
                        };

                        try buffer.append(allocator, points);
                    }
                }
            }

            // Copies the knots (the buffer is freed above) and heap-allocates
            // the mappings slice.  (This used to return `&.{ ... }`, a
            // pointer to a stack temporary, which read back as garbage in
            // optimized builds.)
            return try topology.Topology.init_linear_knots(
                allocator,
                buffer.items,
            );
        },
        .bezier_curve_1d => {
            var buffer: std.ArrayList(curve.ControlPoint) = .empty;
            defer buffer.deinit(allocator);

            if (obj.get("knots"))
                |knots_obj|
            {
                try check_knots_schema(knots_obj.object);

                if (knots_obj.object.get("ControlPoints"))
                    |control_points|
                {
                    const arr = control_points.array;
                    for (arr.items)
                        |child|
                    {
                        // each point
                        const points: curve.ControlPoint = .{
                            .in = read_ordinate(
                                child.array.items[0],
                            ),
                            .out = read_ordinate(
                                child.array.items[1],
                            ),
                        };

                        try buffer.append(allocator, points);
                    }
                }
            }

            const result = try topology.Topology.init_bezier(
                allocator,
                .{
                    .segments = &.{
                        .{
                            .p0 = buffer.items[0],
                            .p1 = buffer.items[1],
                            .p2 = buffer.items[2],
                            .p3 = buffer.items[3],
                        },
                    },
                },
            );

            return result;
        },
    }
}

fn schema_name(
    obj: std.json.ObjectMap,
) ![]const u8
{
    const full_string = (
        if (obj.get("OTIO_SCHEMA"))
            |val|
            val.string
        else
            return error.NotAnOtioSchemaObject
    );

    var split_schema_string = std.mem.splitSequence(
        u8,
        full_string,
        ".",
    );

    return split_schema_string.next() orelse error.MalformedSchemaString;
}

fn read_schema(
    comptime EnumType: type,
    obj: std.json.ObjectMap,
) !EnumType
{
    const name = try schema_name(obj);
    errdefer std.log.err("No schema: {s}\n", .{name});
    return EnumType.schemas.get(name) orelse error.NoSuchSchema;
}

fn check_knots_schema(
    obj: std.json.ObjectMap,
) !void
{
    const name = try schema_name(obj);
    if (!std.mem.eql(u8, name, "ControlPoint2dOrdinateArray"))
    {
        return error.NoSuchSchema;
    }
}

fn read_float(
    obj: std.json.Value,
) opentime.Ordinate.InnerType
{
    return switch (obj) {
        .integer => |i| @floatFromInt(i),
        .float => |f| @floatCast(f),
        else => 0,
    };
}

fn read_ordinate(
    obj: std.json.Value,
) opentime.Ordinate
{
    return switch (obj) {
        inline .integer, .float => |v| opentime.Ordinate.init(v),
        else => .zero,
    };
}

fn read_ordinate_from_rt(
    obj: ?std.json.ObjectMap,
) ?opentime.Ordinate
{
    if (obj)
        |o|
    {
        const value = read_float(o.get("value").?);
        const rate = read_float(o.get("rate").?);

        return opentime.Ordinate.init(value / rate);
    }
    else
    {
        return null;
    }
}

/// The integer frame rate of a RationalTime object, or null if it has none.
/// OTIO writes rates as JSON floats (`24.0`) as often as integers (`24`);
/// both are accepted when the value is a positive whole number.
fn read_rate(
    maybe_obj: ?std.json.ObjectMap,
) ?u32
{
    const obj = maybe_obj orelse return null;
    const value = obj.get("rate") orelse return null;
    const max_rate: f64 = @floatFromInt(std.math.maxInt(u32));
    return switch (value) {
        .integer => |i| (
            if (
                i > 0
                and i <= std.math.maxInt(u32)
            ) @as(u32, @intCast(i))
            else null
        ),
        .float => |f| (
            if (
                f > 0
                and f <= max_rate
                and @floor(f) == f
            ) @as(u32, @intFromFloat(f))
            else null
        ),
        else => null,
    };
}

fn read_time_range(
    maybe_obj: ?std.json.ObjectMap,
) ?interval.ContinuousInterval
{
    if (maybe_obj)
        |o|
    {
        const start_time = (
            read_ordinate_from_rt(o.get("start_time").?.object).?
        );
        const duration = (read_ordinate_from_rt(o.get("duration").?.object).?);
        return .{
            .start = start_time,
            .end = start_time.add(duration),
        };
    }
    else
    {
        return null;
    }
}

fn _read_range(
    maybe_obj: ?std.json.ObjectMap,
) ?interval.ContinuousInterval
{
    if (maybe_obj == null)
    {
        return null;
    }

    const obj = maybe_obj.?;

    // prefer source range
    if (obj.get("source_range"))
        |sr|
    {
        switch (sr) {
            .object => |o| return read_time_range(o),
            else => {},
        }
    }

    // otherwise, fetch the media reference and try available range
    if (obj.get("media_reference"))
        |mr|
    {
        switch (mr) {
            .object => |mr_o|
                if (mr_o.get("available_range"))
                    |ar|
                    {
                        switch (ar) {
                            .object => |o| return read_time_range(o),
                            else => return null,
                        }
                    },
            else => return null,
        }
    }

    return null;
}

fn _read_rate(
    maybe_obj: ?std.json.ObjectMap,
) ?u32
{
    if (maybe_obj == null)
    {
        return null;
    }

    const obj = maybe_obj.?;

    if (obj.get("source_range"))
        |sr|
    {
        switch (sr) {
            .object => |o| {
                if (o.get("start_time"))
                    |st|
                {
                    switch (st) {
                        .object => |sto| return read_rate(sto),
                        else => {},
                    }
                }
            },
            else => {},
        }
    }
    else if (obj.get("media_reference"))
        |mrv|
    {
        switch (mrv) {
            .object => |mr| {
                if (mr.get("available_range"))
                    |ar|
                {
                    switch (ar) {
                        .object => |o| {
                            if (o.get("start_time"))
                                |st|
                            {
                                switch (st) {
                                    .object => |sto| return read_rate(sto),
                                    else => {},
                                }
                            }
                        },
                        else => {},
                    }
                }
            },
            else => {},
        }
    }

    return null;
}

inline fn read_children(
    allocator: std.mem.Allocator,
    children: std.json.Value,
    content_filter: format_m.ReadOptions.ContentFilter,
) error{
    OutOfMemory,
    NotAnOtioSchemaObject,
    NoSuchSchema,
    MalformedSchemaString,
    NotImplemented,
    NotImplementedFetchTopology,
    NotAnOrdinateResult,
    NoOverlap,
    OutOfBounds,
    UnsupportedSpaceError,
    NoSplitForLinearization,
    Overflow,
    InvalidCharacter,
    UnexpectedToken,
    InvalidNumber,
    InvalidEnumTag,
    UnknownField,
    MissingField,
    LengthMismatch,
    DuplicateField,
    OnlyFrameStepOfOneIsSupportedForImageSequences,
}![]otio.CompositionItemHandle
{
    const child_count = children.array.items.len;

    if (child_count == 0)
    {
        return &.{};
    }

    var new_children = try allocator.alloc(
        otio.CompositionItemHandle,
        child_count,
    );
    var current_index: usize = 0;
    errdefer
    {
        for (new_children[0..current_index])
            |*child|
        {
            child.deinit(allocator);
        }
        allocator.free(new_children);
    }

    for (children.array.items)
        |track|
    {
        const new_value = (
            read_otio_object(
                allocator,
                track.object,
                content_filter,
            )
            catch |err| {
                switch (err) {
                    error.NoSuchSchema => {
                        std.log.err(
                            "Skipping: {s}\n",
                            .{
                                (
                                    track.object.get("OTIO_SCHEMA")
                                    orelse std.json.Value{ .string = "" }
                                ).string,
                            },
                        );
                        continue;
                    },
                    else => {
                        return err;
                    },
                }
            }
        );
        new_children[current_index] = new_value;
        current_index += 1;
    }

    // true the allocated size of the slice to the number of children that
    // were
    // readable -- schemas that aren't readable by the zig system get skipped
    if (current_index != new_children.len)
    {
        new_children = try allocator.realloc(
            new_children,
            current_index,
        );
    }

    return new_children;
}

fn _read_maybe(
    comptime ValueType: type,
    obj: std.json.ObjectMap,
    key: []const u8,
) ?ValueType
{
    const type_key: std.meta.Tag(std.json.Value) = switch (ValueType) {
        []const u8 => .string,
        usize, i32, i64, u8, u32 => .integer,
        f64 => .float,
        opentime.ContinuousInterval => .object,
        else => @compileError("Unsupported JSON Type"),
    };

    return (
        if (obj.get(key))
            |val|
            switch (val) {
                type_key => |typed_val|
                    return switch (type_key) {
                        .integer => @intCast(typed_val),
                        .float => @floatCast(typed_val),
                        .string => typed_val,
                        .object => read_time_range(typed_val),
                        else => {},
                    },
                else => return null,
            }
        else
            null
    );
}

fn read_media_reference(
    allocator: std.mem.Allocator,
    media_ref_obj: std.json.ObjectMap,
) !otio.schema.MediaReference
{
    // Read OTIO_SCHEMA to determine reference type
    const schema = (
        _read_maybe(
            []const u8,
            media_ref_obj,
            "OTIO_SCHEMA",
        )
        orelse return .null_picture
    );

    // Parse ImageSequenceReference
    if (
        std.mem.startsWith(
            u8,
            schema,
            "ImageSequenceReference",
        )
    )
    {
        const target_url_base = try allocator.dupe(
            u8,
            _read_maybe(
                []const u8,
                media_ref_obj,
                "target_url_prefix",
            ) orelse "",
        );

        errdefer allocator.free(target_url_base);

        const name_prefix = try allocator.dupe(
            u8,
            _read_maybe(
                []const u8,
                media_ref_obj,
                "name_prefix",
            ) orelse "",
        );
        errdefer allocator.free(name_prefix);

        const name_suffix = try allocator.dupe(
            u8,
            _read_maybe(
                []const u8,
                media_ref_obj,
                "name_suffix",
            ) orelse "",
        );
        errdefer allocator.free(name_suffix);

        // @TODO: start_frame should be an i64
        const start_frame = (
            _read_maybe(
                i64,
                media_ref_obj,
                "start_frame",
            )
            orelse 1
        );

        const frame_step = (
            _read_maybe(
                i32,
                media_ref_obj,
                "frame_step",
            )
            orelse 1
        );
        if (frame_step != 1)
        {
            // @TODO: support frame step of not one for image sequences
            return error.OnlyFrameStepOfOneIsSupportedForImageSequences;
        }

        const frame_zero_padding = (
            _read_maybe(
                u8,
                media_ref_obj,
                "frame_zero_padding",
            )
            orelse 0
        );

        // @TODO: only reads integer rates for image sequences
        const rate = (
            _read_maybe(
                u32,
                media_ref_obj,
                "rate",
            )
            orelse 24
        );

        const missing_frame_policy_str = (
            _read_maybe(
                []const u8,
                media_ref_obj,
                "missing_frame_policy",
            )
            orelse "error"
        );

        const missing_frame_policy: otio.schema.ImageSequenceReference.MissingFramePolicy = (
            .from_maybe_string(
                missing_frame_policy_str,
            )
        );

        // Read available_range to get bounds
        const maybe_bounds = _read_maybe(
            opentime.ContinuousInterval,
            media_ref_obj,
            "available_range",
        );

        return .{
            .data_reference = .{
                .image_sequence = .{
                    .target_url_base = target_url_base,
                    .name_prefix = name_prefix,
                    .name_suffix = name_suffix,
                    .frame_zero_padding = frame_zero_padding,
                    .missing_frame_policy = missing_frame_policy,
                },
            },
            .maybe_bounds_s = maybe_bounds,
            .domain = .picture,
            .maybe_discrete_partition = .{
                .sample_rate_hz = .{
                    .integer = rate,
                },
                .start_index = start_frame,
            },
        };
    }

    // Parse ExternalReference (URI)
    if (std.mem.startsWith(u8, schema, "ExternalReference"))
    {
        const target_url = try allocator.dupe(
            u8,
            _read_maybe(
                []const u8,
                media_ref_obj,
                "target_url",
            ) orelse "",
        );

        const maybe_bounds = _read_maybe(
            opentime.ContinuousInterval,
            media_ref_obj,
            "available_range",
        );

        return .{
            .data_reference = .{
                .uri = .{
                    .target_uri = target_url,
                },
            },
            .maybe_bounds_s = maybe_bounds,
            .domain = .picture,
        };
    }

    // Default to null reference
    return .null_picture;
}

/// The owned copy of `obj`'s non-empty `metadata` object, or null (also
/// for `.all_except_metadata`).
fn read_metadata(
    allocator: std.mem.Allocator,
    obj: std.json.ObjectMap,
    content_filter: format_m.ReadOptions.ContentFilter,
) !?std.json.Value
{
    if (content_filter == .all_except_metadata)
    {
        return null;
    }
    const meta_val = obj.get("metadata") orelse return null;
    if (
        meta_val != .object
        or meta_val.object.count() == 0
    )
    {
        return null;
    }
    // meta_val lives in the JSON parse arena; the caller must own its copy
    return try json_metadata.clone(allocator, meta_val);
}

fn read_markers(
    allocator: std.mem.Allocator,
    markers_array: std.json.Array,
    content_filter: format_m.ReadOptions.ContentFilter,
) ![]otio.Marker
{
    if (markers_array.items.len == 0)
    {
        return try allocator.alloc(otio.Marker, 0);
    }

    var markers = try allocator.alloc(otio.Marker, markers_array.items.len);
    var filled: usize = 0;
    errdefer
    {
        free_markers(allocator, markers[0..filled]);
        allocator.free(markers);
    }

    for (markers_array.items)
        |marker_val|
    {
        // entries that are not objects are skipped
        const marker_obj = switch (marker_val) {
            .object => |o| o,
            else => continue,
        };

        // Read marker name
        const marker_name = (
            try maybe_string(allocator, marker_obj, "name")
            orelse ""
        );
        errdefer allocator.free(marker_name);

        // Read marked_range
        const marked_range = (
            if (marker_obj.get("marked_range"))
                |range_val|
                switch (range_val) {
                    .object => |range_obj| (
                        read_time_range(range_obj)
                        orelse opentime.ContinuousInterval.init(
                            .{ .start = 0, .end = 0 },
                        )
                    ),
                    else =>
                        opentime.ContinuousInterval.init(
                            .{ .start = 0, .end = 0 },
                        ),
                }
            else
                opentime.ContinuousInterval.init(.{ .start = 0, .end = 0 })
        );

        // Read color
        const color: otio.MarkerColor = color_blk: {
            const color_str = (
                (try maybe_string(allocator, marker_obj, "color"))
                orelse break :color_blk .red
            );
            defer allocator.free(color_str);
            break :color_blk otio.MarkerColor.from_string(color_str) orelse .red;
        };

        // Read comment
        const comment = (
            try maybe_string(allocator, marker_obj, "comment")
            orelse ""
        );
        errdefer allocator.free(comment);

        markers[filled] = .{
            .name = marker_name,
            .marked_range = marked_range,
            .color = color,
            .comment = comment,
            .maybe_metadata_json = try read_metadata(
                allocator,
                marker_obj,
                content_filter,
            ),
        };
        filled += 1;
    }

    if (filled != markers.len)
    {
        markers = try allocator.realloc(markers, filled);
    }
    return markers;
}

/// Free `markers` (their strings and metadata, not the slice).
fn free_markers(
    allocator: std.mem.Allocator,
    markers: []otio.Marker,
) void
{
    for (markers)
        |*marker|
    {
        marker.deinit(allocator);
    }
}

/// The markers of OTIO object `obj` (an empty slice if it has none).
fn read_object_markers(
    allocator: std.mem.Allocator,
    obj: std.json.ObjectMap,
    content_filter: format_m.ReadOptions.ContentFilter,
) ![]otio.Marker
{
    const markers_val = (
        obj.get("markers")
        orelse {
            return try allocator.alloc(otio.Marker, 0);
        }
    );
    return switch (markers_val) {
        .array => |arr| try read_markers(allocator, arr, content_filter),
        else => try allocator.alloc(otio.Marker, 0),
    };
}

/// Free markers read by `read_object_markers` (for error paths).
fn free_object_markers(
    allocator: std.mem.Allocator,
    markers: []otio.Marker,
) void
{
    free_markers(allocator, markers);
    allocator.free(markers);
}

fn read_otio_object(
    allocator: std.mem.Allocator,
    obj: std.json.ObjectMap,
    content_filter: format_m.ReadOptions.ContentFilter,
) error{
    OutOfMemory,
    NoSuchSchema,
    NotAnOtioSchemaObject,
    MalformedSchemaString,
    NotImplemented,
    NotImplementedFetchTopology,
    NotAnOrdinateResult,
    NoOverlap,
    OutOfBounds,
    UnsupportedSpaceError,
    NoSplitForLinearization,
    Overflow,
    InvalidCharacter,
    UnexpectedToken,
    InvalidNumber,
    InvalidEnumTag,
    UnknownField,
    MissingField,
    LengthMismatch,
    DuplicateField,
    OnlyFrameStepOfOneIsSupportedForImageSequences,
}!otio.CompositionItemHandle
{
    const schema_enum = try read_schema(
        SerializableObjectTypes,
        obj,
    );

    const name = (try maybe_string(allocator, obj, "name") orelse "");
    errdefer allocator.free(name);

    switch (schema_enum) {
        .timeline => {
            const so_stack = (
                try read_otio_object(
                    allocator,
                    obj.get("tracks").?.object,
                    content_filter,
                )
            );
            errdefer
            {
                var tracks = so_stack;
                tracks.deinit(allocator);
            }
            // Take the whole stack by value, including its markers; the heap
            // cell it was returned in is destroyed below.
            const st = so_stack.stack.*;
            const tl = try allocator.create(otio.Timeline);
            errdefer allocator.destroy(tl);

            // discrete information
            var ddp: otio.schema.DiscretePartitionDomainMap = (
                .no_discretizations
            );

            // fetch parent object if it exists
            if (maybe_object(obj.get("discrete_space_partitions")))
                |json_ddp|
            {
                if (maybe_object(json_ddp.get("presentation")))
                    |json_ddp_pres|
                {
                    inline for (&[_][]const u8{ "picture", "audio" })
                        |field|
                    {
                        if (json_ddp_pres.get(field))
                            |json_domain|
                        {
                            const discrete = &@field(
                                ddp,
                                "maybe_" ++ field,
                            );

                            discrete.* = try read_partition(
                                allocator,
                                json_domain,
                            );
                        }
                    }
                }
            }

            const markers = try read_object_markers(
                allocator,
                obj,
                content_filter,
            );
            errdefer free_object_markers(allocator, markers);

            tl.* = .{
                .name = name,
                .tracks = st,
                .discrete_space_partitions = .{
                    .presentation = ddp,
                },
                .markers = markers,
            };
            allocator.destroy(so_stack.stack);
            return .{ .timeline = tl };
        },
        .stack => {
            const markers = try read_object_markers(
                allocator,
                obj,
                content_filter,
            );
            errdefer free_object_markers(allocator, markers);

            var st = try allocator.create(otio.Stack);
            errdefer allocator.destroy(st);
            st.* = otio.Stack{
                .name = name,
                .children = &.{},
                .markers = markers,
            };

            if (obj.get("children"))
                |children|
            {
                st.children = try read_children(
                    allocator,
                    children,
                    content_filter,
                );
            }

            return .{ .stack = st };
        },
        .track => {
            const markers = try read_object_markers(
                allocator,
                obj,
                content_filter,
            );
            errdefer free_object_markers(allocator, markers);

            var tr = try allocator.create(otio.Track);
            errdefer allocator.destroy(tr);
            tr.* = otio.Track{
                .name = name,
                .children = &.{},
                .markers = markers,
            };

            if (obj.get("children"))
                |children|
            {
                const child_len = children.array.items.len;
                if (child_len > 0)
                {
                    tr.children = try read_children(
                        allocator,
                        children,
                        content_filter,
                    );
                }
            }

            return .{ .track = tr };
        },
        .clip => {
            const range = _read_range(obj);

            const maybe_rate = _read_rate(obj);

            const maybe_metadata = try read_metadata(
                allocator,
                obj,
                content_filter,
            );
            errdefer if (maybe_metadata)
                |metadata|
            {
                json_metadata.deinit(allocator, metadata);
            };

            const markers = try read_object_markers(
                allocator,
                obj,
                content_filter,
            );
            errdefer free_object_markers(allocator, markers);

            // Read media reference if present
            const media_ref = (
                if (obj.get("media_reference"))
                    |mr_val|
                    switch (mr_val) {
                        .object => |mr_obj|
                            try read_media_reference(
                                allocator,
                                mr_obj,
                            ),
                        else => otio.schema.MediaReference.null_picture,
                    }
                else
                    otio.schema.MediaReference.null_picture
            );
            errdefer media_ref.deinit(allocator);

            var cl = try allocator.create(otio.Clip);
            cl.* = .{
                .name = name,
                .maybe_bounds_s = range,
                .media = media_ref,
                .maybe_metadata_json = maybe_metadata,
                .markers = markers,
            };

            // Set discrete partition from rate if available and not already
            // set
            if (maybe_rate)
                |rate|
            {
                if (cl.media.maybe_discrete_partition == null)
                {
                    cl.media.maybe_discrete_partition = .{
                        .sample_rate_hz = .{ .integer = rate },
                    };
                }
            }

            return .{ .clip = cl };
        },
        .gap => {
            const source_range = _read_range(obj);

            const markers = try read_object_markers(
                allocator,
                obj,
                content_filter,
            );
            errdefer free_object_markers(allocator, markers);

            const bounds_s = source_range orelse return error.MissingField;
            const gp = try allocator.create(otio.Gap);
            gp.* = .{
                .name = name,
                .bounds_s = bounds_s,
                .markers = markers,
            };

            return .{ .gap = gp };
        },
        .warp => {
            const child_obj = (
                maybe_object(obj.get("child"))
                orelse {
                    return error.MissingField;
                }
            );
            const transform_obj = (
                maybe_object(obj.get("transform"))
                orelse {
                    return error.MissingField;
                }
            );
            var child = try read_otio_object(
                allocator,
                child_obj,
                content_filter,
            );
            errdefer child.deinit(allocator);
            const transform = try read_transform(allocator, transform_obj);
            errdefer transform.deinit(allocator);

            const wp = try allocator.create(otio.Warp);
            wp.* = .{
                .name = name,
                .child = child,
                .transform = transform,
            };

            std.debug.assert(wp.transform.mappings.len != 0);

            return .{ .warp = wp };
        },
        .transition => {
            // Handle missing container field (v0 -> v1 upgrade)
            var container = (
                if (obj.get("container"))
                    |container_value|
                    blk: {
                        const container_json = try read_otio_object(
                            allocator,
                            container_value.object,
                            content_filter,
                        );
                        // the whole stack by value, including its markers
                        const result = container_json.stack.*;
                        allocator.destroy(container_json.stack);
                        break :blk result;
                    }
                else
                    otio.Stack{
                        .name = "",
                        .children = &.{},
                    }
            );
            errdefer container.deinit(allocator);

            // Handle a missing or empty kind (use transition_type or the
            // default)
            var kind = (
                if (try maybe_string(allocator, obj, "kind"))
                    |k|
                    k
                else if (try maybe_string(allocator, obj, "transition_type"))
                    |tt|
                    tt
                else
                    ""
            );
            if (kind.len == 0)
            {
                allocator.free(kind);
                kind = try allocator.dupe(u8, DEFAULT_TRANSITION_KIND);
            }
            errdefer allocator.free(kind);

            const tx = try allocator.create(otio.Transition);
            tx.* = .{
                .name = name,
                .container = container,
                .kind = kind,
                .maybe_bounds_s = null,
            };

            return .{ .transition = tx };
        },
    }

    return error.NotImplemented;
}

/// Read OTIO JSON from a file path.
pub fn read_from_file(
    in_allocator: std.mem.Allocator,
    io: std.Io,
    file_path: string.latin_s8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !otio.CompositionItemHandle
{
    const fi = try std.Io.Dir.cwd().openFile(io, file_path, .{});
    defer fi.close(io);

    var file_reader = fi.reader(io, &.{});
    const source = try file_reader.interface.allocRemaining(
        in_allocator,
        .limited(1024 * 1024),
    );
    defer in_allocator.free(source);

    return try read_from_string(
        in_allocator,
        source,
        content_filter,
    );
}

/// Read OTIO JSON from string
pub fn read_from_string(
    in_allocator: std.mem.Allocator,
    json_source: []const u8,
    content_filter: format_m.ReadOptions.ContentFilter,
) !otio.CompositionItemHandle
{
    var arena = std.heap.ArenaAllocator.init(in_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const result = try parse_otio_json(allocator, json_source);
    if (result != .object)
    {
        return error.NotAnOtioSchemaObject;
    }

    return read_otio_object(
        in_allocator,
        result.object,
        content_filter,
    );
}

/// Parse OTIO JSON.  OTIO's writer (RapidJSON with `kWriteNanAndInfFlag`)
/// writes non-finite numbers as the bare tokens `NaN`, `Infinity` and
/// `-Infinity`, which are not JSON, and its reader (`kParseNanAndInfFlag`)
/// also accepts `Inf` and `-Inf`.  If the standard parse fails, those
/// tokens are replaced by placeholder strings, the text is parsed again,
/// and the placeholders are turned back into floats.  Allocates with
/// `arena`.
fn parse_otio_json(
    arena: std.mem.Allocator,
    source: []const u8,
) !std.json.Value
{
    return (
        std.json.parseFromSliceLeaky(std.json.Value, arena, source, .{})
        catch |err| {
            if (err != error.SyntaxError)
            {
                return err;
            }
            const rewritten = (
                try replace_non_finite(arena, source)
                orelse return err
            );
            var value = try std.json.parseFromSliceLeaky(
                std.json.Value,
                arena,
                rewritten,
                .{},
            );
            restore_non_finite(&value);
            return value;
        }
    );
}

/// Placeholder strings for non-finite numbers (a NUL byte cannot occur in
/// OTIO strings), and the values they stand for.
/// The tokens are exactly those RapidJSON's `kParseNanAndInfFlag` accepts,
/// longest first.
const NON_FINITE = [_]struct { []const []const u8, []const u8, f64 }{
    .{ &.{ "-Infinity", "-Inf" }, "\\u0000-inf", -std.math.inf(f64) },
    .{ &.{ "Infinity", "Inf" }, "\\u0000inf", std.math.inf(f64) },
    .{ &.{"NaN"}, "\\u0000nan", std.math.nan(f64) },
};

/// `source` with bare non-finite number tokens (outside strings) replaced
/// by placeholder strings, or null if there are none.
fn replace_non_finite(
    arena: std.mem.Allocator,
    source: []const u8,
) !?[]const u8
{
    var result: std.ArrayList(u8) = .empty;
    var replaced = false;
    var in_string = false;
    var i: usize = 0;
    scan: while (i < source.len)
    {
        const char = source[i];
        if (in_string)
        {
            if (char == '\\')
            {
                try result.appendSlice(
                    arena,
                    source[i..@min(i + 2, source.len)],
                );
                i += 2;
                continue;
            }
            in_string = char != '"';
        }
        else if (char == '"')
        {
            in_string = true;
        }
        else
        {
            for (NON_FINITE)
                |entry|
            {
                for (entry[0])
                    |token|
                {
                    const end = i + token.len;
                    const at_token = (
                        std.mem.startsWith(u8, source[i..], token)
                        and (
                            end == source.len
                            or !std.ascii.isAlphanumeric(source[end])
                        )
                    );
                    if (at_token)
                    {
                        try result.print(arena, "\"{s}\"", .{entry[1]});
                        replaced = true;
                        i = end;
                        continue :scan;
                    }
                }
            }
        }
        try result.append(arena, char);
        i += 1;
    }
    return if (replaced) result.items else null;
}

/// Turn the placeholder strings of `replace_non_finite` back into floats.
fn restore_non_finite(
    value: *std.json.Value,
) void
{
    switch (value.*) {
        .string => |str| {
            if (
                str.len == 0
                or str[0] != 0
            )
            {
                return;
            }
            inline for (NON_FINITE)
                |entry|
            {
                // the placeholder as parsed: "\u0000" is one NUL byte
                if (std.mem.eql(u8, str[1..], entry[1]["\\u0000".len..]))
                {
                    value.* = .{ .float = entry[2] };
                    return;
                }
            }
        },
        .array => |arr| {
            for (arr.items)
                |*item|
            {
                restore_non_finite(item);
            }
        },
        .object => |obj| {
            var iter = obj.iterator();
            while (iter.next())
                |entry|
            {
                restore_non_finite(entry.value_ptr);
            }
        },
        else => {},
    }
}

test "legacy_json: read a simple OTIO file"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    var artifacts = try test_output.ArtifactDir.init(io);
    defer artifacts.deinit();
    var path_buf: [test_output.MAX_PATH_BYTES]u8 = undefined;

    const root = "simple_cut";
    const otio_fpath = root ++ ".otio";
    const dot_fpath = root ++ ".dot";

    var tl_ref = try read_from_file(
        std.testing.allocator,
        io,
        "sample_otio_files/" ++ otio_fpath,
        .all,
    );
    defer tl_ref.deinit(allocator);

    const track0 = tl_ref.timeline.tracks.children[0].track;

    if (std.mem.eql(u8, root, "simple_cut"))
    {
        try expect_equal(
            @as(usize, 1),
            tl_ref.timeline.tracks.children.len,
        );

        try expect_equal(@as(usize, 4), track0.children.len);
        try std.testing.expectEqualStrings(
            "Clip-001",
            track0.children[0].clip.name,
        );
    }

    const target_clip_ptr = track0.children[0];

    var tl_pres_projection_builder = (
        try otio.TemporalProjectionBuilder.init_from(
            allocator,
            tl_ref.space_node(.presentation),
        )
    );
    defer tl_pres_projection_builder.deinit(allocator);

    const tl_output_to_clip_media = (
        try tl_pres_projection_builder.projection_operator_to(
            allocator,
            target_clip_ptr.space_node(.media),
        )
    );

    try tl_pres_projection_builder.tree.write_dot_graph(
        allocator,
        io,
        try artifacts.file_path(&path_buf, dot_fpath),
        "read_from_file_test",
        .{},
    );

    try opentime.expect_ordinate_equal(
        0.175,
        try tl_output_to_clip_media.project_instantaneous_cc(
            opentime.Ordinate.init(0.05),
        ).ordinate(),
    );
}

test "legacy_json: read multiple OTIO fixtures"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    const root = "multiple_track";
    const otio_fpath = root ++ ".otio";

    var tl = try read_from_file(
        std.testing.allocator,
        io,
        "sample_otio_files/" ++ otio_fpath,
        .all,
    );
    defer tl.deinit(allocator);
}

test "legacy_json: read OTIO with all_except_metadata"
{
    const allocator = std.testing.allocator;
    const io = std.testing.io;

    const otio_file = "sample_otio_files/simple_cut.otio";

    // Read with all content
    var tl_all = try read_from_file(
        allocator,
        io,
        otio_file,
        .all,
    );
    defer tl_all.deinit(allocator);

    // Read with metadata skipped
    var tl_no_meta = try read_from_file(
        allocator,
        io,
        otio_file,
        .all_except_metadata,
    );
    defer tl_no_meta.deinit(allocator);

    // Both should have the same structure
    try expect_equal(
        tl_all.timeline.tracks.children.len,
        tl_no_meta.timeline.tracks.children.len,
    );

    // Check clips in both still have names
    const track_all = tl_all.timeline.tracks.children[0].track;
    const track_no_meta = tl_no_meta.timeline.tracks.children[0].track;

    try expect_equal(track_all.children.len, track_no_meta.children.len);

    // First clip should have the same name in both
    if (track_all.children[0].clip.name.len > 0)
    {
        try std.testing.expectEqualStrings(
            track_all.children[0].clip.name,
            track_no_meta.children[0].clip.name,
        );
    }
}

// ----------------------------------------------------------------------------
// Codec interface (see adapter.zig)
// ----------------------------------------------------------------------------

/// Kind of an OTIO transition that names none.
const DEFAULT_TRANSITION_KIND = "SMPTE_Dissolve";

/// Name of the track created when a non-timeline OTIO root (e.g. a bare
/// Clip) is wrapped in a timeline.
const WRAPPER_TRACK_NAME = "Track-001";

/// The OTIO root `handle` as a timeline (taking ownership of it): a
/// timeline as is, a stack as the timeline's tracks, a track as its only
/// track, and any other item wrapped in a track.  Collections are
/// `error.UnsupportedRootObject`.
fn as_timeline(
    allocator: std.mem.Allocator,
    handle: otio.CompositionItemHandle,
) !*otio.schema.Timeline
{
    var owned = handle;
    errdefer owned.deinit(allocator);

    const name = switch (handle) {
        .timeline => |tl| return tl,
        .collection => return error.UnsupportedRootObject,
        inline else => |item| item.name,
    };

    const result = try allocator.create(otio.schema.Timeline);
    errdefer allocator.destroy(result);
    result.* = .{ .name = try allocator.dupe(u8, name) };
    errdefer allocator.free(result.name);

    switch (handle) {
        .stack => |stack| {
            result.tracks = stack.*;
            allocator.destroy(stack);
        },
        .track => {
            result.tracks.children = try allocator.dupe(
                otio.CompositionItemHandle,
                &.{handle},
            );
        },
        else => {
            const track = try allocator.create(otio.schema.Track);
            errdefer allocator.destroy(track);
            track.* = .{
                .name = try allocator.dupe(u8, WRAPPER_TRACK_NAME),
                .children = try allocator.dupe(
                    otio.CompositionItemHandle,
                    &.{handle},
                ),
            };
            result.tracks.children = try allocator.dupe(
                otio.CompositionItemHandle,
                &.{.init(track)},
            );
        },
    }
    return result;
}

/// OTIO: legacy OpenTimelineIO v1 JSON.  Read-only; timeline roots only
/// (other root objects are wrapped in a timeline).
pub const TimelineCodec = struct {
    /// Read legacy OTIO JSON as a version-zero timeline for the upgrade
    /// pipeline.
    pub fn read(
        allocator: std.mem.Allocator,
        reader: *std.Io.Reader,
        options: format_m.ReadOptions,
    ) !format_m.Document(*otio.schema.Timeline)
    {
        const source = try reader.allocRemaining(allocator, .unlimited);
        defer allocator.free(source);

        const handle = try read_from_string(
            allocator,
            source,
            options.content_filter,
        );
        return .{
            .schema_version = versioning.CURRENT_SCHEMA_VERSION,
            .content = try as_timeline(allocator, handle),
        };
    }
};

/// Test helper: import an OTIO file through the codec.
fn test_import(
    allocator: std.mem.Allocator,
    path: []const u8,
) !*otio.schema.Timeline
{
    const bytes = (
        try std.Io.Dir.cwd().readFileAlloc(
            std.testing.io,
            path,
            allocator,
            .unlimited,
        )
    );
    defer allocator.free(bytes);
    var reader: std.Io.Reader = .fixed(bytes);
    const doc = try TimelineCodec.read(allocator, &reader, .{});
    return doc.content;
}

test "legacy_json: non-finite numbers and huge integers are read"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    // a token inside a string is left alone
    const value = try parse_otio_json(
        allocator,
        "{\"a\": NaN, \"b\": [-Infinity, Inf], \"c\": \"NaN Inf\"}",
    );
    try std.testing.expect(std.math.isNan(value.object.get("a").?.float));
    const b = value.object.get("b").?.array.items;
    try std.testing.expectEqual(-std.math.inf(f64), b[0].float);
    try std.testing.expectEqual(std.math.inf(f64), b[1].float);
    try std.testing.expectEqualStrings(
        "NaN Inf",
        value.object.get("c").?.string,
    );

    // the sample OTIO writes with them
    const tl = try test_import(allocator, "otio_sample_data/big_int.otio");
    const clip = tl.tracks.children[0].track.children[0].clip;
    const meta = clip.maybe_metadata_json.?.object;
    const floats = meta.get("float").?.object;
    // too big for an i64: kept as a float
    try std.testing.expect(
        meta.get("int_test").?.object.get("int128").?.float > 1e38,
    );
    try std.testing.expectEqual(
        std.math.inf(f64),
        floats.get("floatinf").?.float,
    );
    try std.testing.expectEqual(
        -std.math.inf(f64),
        floats.get("floatneginf").?.float,
    );
    try std.testing.expect(std.math.isNan(floats.get("floatnan").?.float));
}

test "legacy_json: a document failing partway leaks nothing"
{
    // a clip (with metadata and a marker) and a transition are built
    // before the gap without a range fails the read
    const source =
        \\{
        \\  "OTIO_SCHEMA": "Timeline.1", "name": "broken",
        \\  "tracks": { "OTIO_SCHEMA": "Stack.1", "name": "tracks",
        \\    "markers": [{ "OTIO_SCHEMA": "Marker.2", "name": "m" }],
        \\    "children": [{ "OTIO_SCHEMA": "Track.1", "name": "V1",
        \\      "children": [
        \\        { "OTIO_SCHEMA": "Clip.2", "name": "c",
        \\          "metadata": { "k": [1, "two"] },
        \\          "markers": [{ "OTIO_SCHEMA": "Marker.2", "name": "cm",
        \\                        "comment": "note", "metadata": { "x": 1 } }],
        \\          "media_references": {} },
        \\        { "OTIO_SCHEMA": "Transition.1", "name": "t",
        \\          "transition_type": "SMPTE_Dissolve" },
        \\        { "OTIO_SCHEMA": "Gap.1", "name": "no range" }
        \\      ] }] }
        \\}
    ;
    try std.testing.expectError(
        error.MissingField,
        read_from_string(std.testing.allocator, source, .all),
    );
}

test "legacy_json: imported transitions without a kind get the default"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const original = (
        try std.Io.Dir.cwd().readFileAlloc(
            std.testing.io,
            "otio_sample_data/transition.otio",
            allocator,
            .unlimited,
        )
    );
    // drop the transition kind
    const without_kind = try std.mem.replaceOwned(
        u8,
        allocator,
        original,
        "\"transition_type\": \"SMPTE_Dissolve\"",
        "\"transition_type\": \"\"",
    );
    try std.testing.expect(!std.mem.eql(u8, original, without_kind));

    var reader: std.Io.Reader = .fixed(without_kind);
    const doc = try TimelineCodec.read(allocator, &reader, .{});
    try std.testing.expectEqual(
        versioning.CURRENT_SCHEMA_VERSION,
        doc.schema_version,
    );

    var transitions: usize = 0;
    for (doc.content.tracks.children)
        |child|
    {
        if (child != .track)
        {
            continue;
        }
        for (child.track.children)
            |item|
        {
            if (item == .transition)
            {
                try std.testing.expectEqualStrings(
                    "SMPTE_Dissolve",
                    item.transition.kind,
                );
                transitions += 1;
            }
        }
    }
    try std.testing.expect(transitions > 0);
}

test "legacy_json: whole-number float rates infer discrete partitions"
{
    const allocator = std.testing.allocator;

    // OTIO writes `"rate": 24.0`; that must be treated like `"rate": 24`.
    const timeline = try test_import(
        allocator,
        "test_files/simple_cut_with_markers.otio",
    );
    defer
    {
        timeline.deinit(allocator);
        allocator.destroy(timeline);
    }

    const clip = timeline.tracks.children[0].track.children[0].clip;
    try std.testing.expect(clip.media.maybe_discrete_partition != null);
}

test "legacy_json: a bare root object is wrapped in Track-001"
{
    const allocator = std.testing.allocator;

    const timeline = try test_import(allocator, "test_files/just_clip.otio");
    defer
    {
        timeline.deinit(allocator);
        allocator.destroy(timeline);
    }

    const tracks = timeline.tracks.children;
    try std.testing.expectEqual(@as(usize, 1), tracks.len);
    try std.testing.expectEqualStrings(
        WRAPPER_TRACK_NAME,
        tracks[0].track.name,
    );
    try std.testing.expect(tracks[0].track.children[0] == .clip);
}

test "legacy_json: read Integer and Rational sample rates"
{
    const allocator = std.testing.allocator;
    const timeline = try test_import(
        allocator,
        "test_files/single_discrete_clip.otio",
    );
    defer
    {
        timeline.deinit(allocator);
        allocator.destroy(timeline);
    }
    const picture = (
        timeline.discrete_space_partitions.presentation.maybe_picture.?
    );
    try std.testing.expectEqual(24, picture.sample_rate_hz.integer);
    try std.testing.expectEqual(100, picture.start_index);

    const source =
        \\{"sample_rate_hz":{"Rational":{"num":24000,"den":1001}}}
    ;
    const parsed = try std.json.parseFromSlice(
        std.json.Value,
        allocator,
        source,
        .{},
    );
    defer parsed.deinit();
    const partition = try read_partition(allocator, parsed.value);
    try std.testing.expectEqual(24000, partition.sample_rate_hz.rational.num);
    try std.testing.expectEqual(1001, partition.sample_rate_hz.rational.den);
    try std.testing.expectEqual(0, partition.start_index);
}
