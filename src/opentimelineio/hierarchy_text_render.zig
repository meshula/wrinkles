//! Text rendering of a timeline or collection as a tree, like `tree`
//! (used by otio-hierarchy-view).

const std = @import("std");

const opentime = @import("opentime");
const sampling = @import("sampling");
const schema = @import("schema.zig");
const references = @import("references.zig");

const Handle = references.CompositionItemHandle;

const UNICODE_HEADER_LINE: [61][3]u8 = @splat("═".*);
const ASCII_HEADER_LINE: [67]u8 = @splat('=');

/// Tree drawing character set - holds string constants for tree rendering.
/// Use `unicode` or `ascii` constants for the appropriate character set.
pub const TreeChars = struct {
    branch: []const u8,
    last: []const u8,
    vertical: []const u8,
    space: []const u8,
    header_line: []const u8,
    vertical_single: []const u8,

    /// Unicode (fancy) tree characters
    pub const unicode = TreeChars{
        .branch = "\u{251C}\u{2500}\u{2500} ",
        .last = "\u{2514}\u{2500}\u{2500} ",
        .vertical = "\u{2502}   ",
        .space = "    ",
        .header_line = std.mem.asBytes(&UNICODE_HEADER_LINE),
        .vertical_single = "\u{2502}",
    };

    /// ASCII tree characters
    pub const ascii = TreeChars{
        .branch = "+-- ",
        .last = "+-- ",
        .vertical = "|   ",
        .space = "    ",
        .header_line = &ASCII_HEADER_LINE,
        .vertical_single = "|",
    };
};

/// How to render.
pub const Options = struct {
    chars: TreeChars = .unicode,
    /// Show the metadata of clips, markers and the root.
    show_metadata: bool = false,
};

pub const Error = std.Io.Writer.Error || std.mem.Allocator.Error;

/// Render a timeline: its name (and metadata), then its tracks.  Prefixes
/// for nested lines are allocated with `allocator` (use an arena).
pub fn render_timeline(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    timeline: *const schema.Timeline,
    options: Options,
) Error!void
{
    try writer.print("Timeline: {s}\n", .{name_or(timeline.name)});
    if (options.show_metadata)
    {
        try write_metadata(writer, timeline.maybe_metadata_map, "  ");
    }
    try writer.print("{s}\n", .{options.chars.vertical_single});
    try render_stack_node(
        allocator,
        writer,
        timeline.tracks,
        "(tracks)",
        "",
        true,
        options,
    );
}

/// Render a collection: its name, description (and metadata), then its
/// items.  Prefixes are allocated with `allocator` (use an arena).
pub fn render_collection(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    collection: *const schema.Collection,
    options: Options,
) Error!void
{
    try writer.print("Collection: {s}\n", .{name_or(collection.name)});
    if (collection.description.len > 0)
    {
        try writer.print("  description: {s}\n", .{collection.description});
    }
    if (options.show_metadata)
    {
        try write_metadata(writer, collection.maybe_metadata_json, "  ");
    }
    try writer.print("{s}\n", .{options.chars.vertical_single});
    try render_children(allocator, writer, collection.children, "", options);
}

/// Render a composition item and its children.
pub fn render_item(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    item: Handle,
    prefix: []const u8,
    is_last: bool,
    options: Options,
) Error!void
{
    const chars = options.chars;
    const connector = if (is_last) chars.last else chars.branch;
    const child_prefix = try std.fmt.allocPrint(
        allocator,
        "{s}{s}",
        .{ prefix, if (is_last) chars.space else chars.vertical },
    );
    // lines under an item with children keep the tree's vertical line
    const node_lead = try std.fmt.allocPrint(
        allocator,
        "{s}{s}       ",
        .{ child_prefix, chars.vertical_single },
    );
    const leaf_lead = try std.fmt.allocPrint(
        allocator,
        "{s}    ",
        .{child_prefix},
    );

    switch (item) {
        .timeline => |timeline| {
            try writer.print(
                "{s}{s}Timeline: {s}\n",
                .{ prefix, connector, name_or(timeline.name) },
            );
            if (options.show_metadata)
            {
                try write_metadata(
                    writer,
                    timeline.maybe_metadata_map,
                    leaf_lead,
                );
            }
            try render_markers(writer, timeline.markers, node_lead, options);
            try render_stack_node(
                allocator,
                writer,
                timeline.tracks,
                "(tracks)",
                child_prefix,
                true,
                options,
            );
        },
        .stack => |stack| {
            try render_stack_node(
                allocator,
                writer,
                stack.*,
                "(unnamed)",
                prefix,
                is_last,
                options,
            );
        },
        .track => |track| {
            try writer.print(
                "{s}{s}Track: {s}",
                .{ prefix, connector, name_or(track.name) },
            );
            try write_bounds(writer, track.maybe_bounds_s, null);
            try writer.print(" ({d} children)\n", .{track.children.len});
            try render_markers(writer, track.markers, node_lead, options);
            try render_children(
                allocator,
                writer,
                track.children,
                child_prefix,
                options,
            );
        },
        .clip => |clip| {
            try writer.print(
                "{s}{s}Clip: {s}",
                .{ prefix, connector, name_or(clip.name) },
            );
            // the clip's bounds, or its media's
            try write_bounds(
                writer,
                clip.maybe_bounds_s orelse clip.media.maybe_bounds_s,
                clip.media.maybe_discrete_partition,
            );
            try writer.print(
                "\n{s}media: {s}\n",
                .{
                    leaf_lead,
                    switch (clip.media.data_reference) {
                        .uri => |uri| uri.target_uri,
                        .signal => "(signal)",
                        .image_sequence => "(image sequence)",
                        .null => "(no media)",
                    },
                },
            );
            if (options.show_metadata)
            {
                try write_metadata(
                    writer,
                    clip.maybe_metadata_json,
                    leaf_lead,
                );
            }
            try render_markers(writer, clip.markers, leaf_lead, options);
        },
        .gap => |gap| {
            try writer.print(
                "{s}{s}Gap: {s}",
                .{ prefix, connector, name_or(gap.name) },
            );
            try write_bounds(writer, gap.bounds_s, null);
            try writer.writeAll("\n");
            try render_markers(writer, gap.markers, leaf_lead, options);
        },
        .warp => |warp| {
            try writer.print(
                "{s}{s}Warp: {s}\n",
                .{ prefix, connector, name_or(warp.name) },
            );
            try render_item(
                allocator,
                writer,
                warp.child,
                child_prefix,
                true,
                options,
            );
        },
        .transition => |transition| {
            try writer.print(
                "{s}{s}Transition: {s} (kind: {s})",
                .{
                    prefix,
                    connector,
                    name_or(transition.name),
                    transition.kind,
                },
            );
            try write_bounds(writer, transition.maybe_bounds_s, null);
            try writer.writeAll("\n");
            try render_children(
                allocator,
                writer,
                transition.container.children,
                child_prefix,
                options,
            );
        },
        .collection => |collection| {
            try writer.print(
                "{s}{s}Collection: {s}\n",
                .{ prefix, connector, name_or(collection.name) },
            );
            try render_children(
                allocator,
                writer,
                collection.children,
                child_prefix,
                options,
            );
        },
    }
}

fn render_children(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    children: []const Handle,
    prefix: []const u8,
    options: Options,
) Error!void
{
    for (children, 0..)
        |child, i|
    {
        try render_item(
            allocator,
            writer,
            child,
            prefix,
            i == children.len - 1,
            options,
        );
    }
}

/// A stack's line (named `default_name` if it has no name), its markers
/// and its children.
fn render_stack_node(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    stack: schema.Stack,
    default_name: []const u8,
    prefix: []const u8,
    is_last: bool,
    options: Options,
) Error!void
{
    const chars = options.chars;
    try writer.print(
        "{s}{s}Stack: {s}",
        .{
            prefix,
            if (is_last) chars.last else chars.branch,
            if (stack.name.len > 0) stack.name else default_name,
        },
    );
    try write_bounds(writer, stack.maybe_bounds_s, null);
    try writer.writeAll("\n");

    const child_prefix = try std.fmt.allocPrint(
        allocator,
        "{s}{s}",
        .{ prefix, if (is_last) chars.space else chars.vertical },
    );
    const node_lead = try std.fmt.allocPrint(
        allocator,
        "{s}{s}       ",
        .{ child_prefix, chars.vertical_single },
    );
    try render_markers(writer, stack.markers, node_lead, options);
    try render_children(
        allocator,
        writer,
        stack.children,
        child_prefix,
        options,
    );
}

/// The marker count, then one line per marker (and its metadata), each
/// line starting with `lead`.
fn render_markers(
    writer: *std.Io.Writer,
    markers: []const schema.Marker,
    lead: []const u8,
    options: Options,
) Error!void
{
    if (markers.len == 0)
    {
        return;
    }
    try writer.print("{s}markers: {d} marker(s)\n", .{ lead, markers.len });
    for (markers, 1..)
        |marker, number|
    {
        try writer.print(
            "{s}  [{d}] {s} ({t}) [{d:.2}s - {d:.2}s]\n",
            .{
                lead,
                number,
                name_or(marker.name),
                marker.color,
                marker.marked_range.start.as(f64),
                marker.marked_range.end.as(f64),
            },
        );
        if (options.show_metadata)
        {
            var buffer: [256]u8 = undefined;
            const marker_lead = (
                std.fmt.bufPrint(
                    &buffer,
                    "{s}      ",
                    .{lead},
                )
                catch lead
            );
            try write_metadata(
                writer,
                marker.maybe_metadata_json,
                marker_lead,
            );
        }
    }
}

/// ` [start - end]` in seconds, plus `(i - j @ rate)` sample indices if
/// there is a discrete partition; nothing without bounds.
fn write_bounds(
    writer: *std.Io.Writer,
    maybe_bounds: ?opentime.ContinuousInterval,
    maybe_discrete: ?sampling.SampleIndexGenerator,
) Error!void
{
    const bounds = maybe_bounds orelse return;
    try writer.print(
        " [{d:.2}s - {d:.2}s]",
        .{ bounds.start.as(f64), bounds.end.as(f64) },
    );
    const discrete = maybe_discrete orelse return;
    try writer.print(
        " ({d} - {d} @ ",
        .{
            discrete.index_at_ordinate(bounds.start),
            discrete.index_at_ordinate(bounds.end),
        },
    );
    switch (discrete.sample_rate_hz) {
        .integer => |rate| try writer.print("{d} hz)", .{rate}),
        .rational => |rate|
            try writer.print(
                "{d}/{d} hz)",
                .{ rate.num, rate.den },
            ),
    }
}

fn name_or(
    name: []const u8,
) []const u8
{
    return if (name.len > 0) name else "(unnamed)";
}

/// `metadata:` and the value below it, each line starting with `lead`;
/// nothing without metadata.
fn write_metadata(
    writer: *std.Io.Writer,
    maybe_json: ?std.json.Value,
    lead: []const u8,
) Error!void
{
    const json = maybe_json orelse return;
    try writer.print("{s}metadata:\n", .{lead});
    try render_metadata_value(writer, json, lead, 2);
}

/// Render a metadata value on lines starting with `prefix` and `indent`
/// spaces: objects as `key: value` (nested values indented by 2 more),
/// arrays one item per line between `[` and `]`.
pub fn render_metadata_value(
    writer: *std.Io.Writer,
    value: std.json.Value,
    prefix: []const u8,
    indent: usize,
) std.Io.Writer.Error!void
{
    switch (value) {
        .array => |arr| {
            try write_line_start(writer, prefix, indent);
            try writer.writeAll("[\n");
            for (arr.items)
                |item|
            {
                try render_metadata_value(writer, item, prefix, indent + 2);
            }
            try write_line_start(writer, prefix, indent);
            try writer.writeAll("]\n");
        },
        .object => |map| {
            var iter = map.iterator();
            while (iter.next())
                |entry|
            {
                try write_line_start(writer, prefix, indent);
                try writer.print("{s}:", .{entry.key_ptr.*});
                switch (entry.value_ptr.*) {
                    .array, .object => {
                        try writer.writeAll("\n");
                        try render_metadata_value(
                            writer,
                            entry.value_ptr.*,
                            prefix,
                            indent + 2,
                        );
                    },
                    else => {
                        try writer.writeAll(" ");
                        try render_metadata_value_inline(
                            writer,
                            entry.value_ptr.*,
                        );
                        try writer.writeAll("\n");
                    },
                }
            }
        },
        else => {
            try write_line_start(writer, prefix, indent);
            try render_metadata_value_inline(writer, value);
            try writer.writeAll("\n");
        },
    }
}

fn write_line_start(
    writer: *std.Io.Writer,
    prefix: []const u8,
    indent: usize,
) std.Io.Writer.Error!void
{
    try writer.writeAll(prefix);
    try writer.splatByteAll(' ', indent);
}

/// Render a metadata value on one line (`[...]` / `{...}` for containers).
pub fn render_metadata_value_inline(
    writer: *std.Io.Writer,
    value: std.json.Value,
) std.Io.Writer.Error!void
{
    switch (value) {
        .null => try writer.writeAll("null"),
        .bool => |b| try writer.print("{}", .{b}),
        .integer => |i| try writer.print("{d}", .{i}),
        .float => |f| try writer.print("{d}", .{f}),
        .number_string, .string => |s| try writer.print("\"{s}\"", .{s}),
        .array => try writer.writeAll("[...]"),
        .object => try writer.writeAll("{...}"),
    }
}

// ----------------------------------------------------------------------------
// Tests
// ----------------------------------------------------------------------------

/// Test helper: a heap copy of `value` (in `allocator`) as a handle.
fn test_handle(
    allocator: std.mem.Allocator,
    value: anytype,
) !Handle
{
    const ptr = try allocator.create(@TypeOf(value));
    ptr.* = value;
    return .init(ptr);
}

/// A small timeline: one track with a clip (metadata, a marker) and a gap.
fn test_timeline(
    allocator: std.mem.Allocator,
) !*schema.Timeline
{
    const metadata = try std.json.parseFromSliceLeaky(
        std.json.Value,
        allocator,
        (
            "{\"scene\": \"001\", \"takes\": [1, 2], \"camera\": {\"id\": "
            ++ "\"A\"}}"
        ),
        .{},
    );
    const markers = try allocator.dupe(
        schema.Marker,
        &.{
            .{
                .name = "note",
                .marked_range = .init(.{ .start = 0.5, .end = 1 }),
                .color = .green,
                .maybe_metadata_json = .{ .bool = true },
            },
        },
    );
    const clip = try test_handle(
        allocator,
        schema.Clip{
            .name = "shot",
            .maybe_bounds_s = .init(.{ .start = 0, .end = 2 }),
            .media = .{
                .data_reference = .{ .uri = .{ .target_uri = "a.mov" } },
                .maybe_bounds_s = null,
                .domain = .picture,
                .maybe_discrete_partition = .{
                    .sample_rate_hz = .{ .integer = 24 },
                },
            },
            .maybe_metadata_json = metadata,
            .markers = markers,
        },
    );
    const gap = try test_handle(
        allocator,
        schema.Gap{ .bounds_s = .init(.{ .start = 0, .end = 1 }) },
    );
    const track = try test_handle(
        allocator,
        schema.Track{
            .name = "V1",
            .children = try allocator.dupe(Handle, &.{ clip, gap }),
        },
    );

    const result = try allocator.create(schema.Timeline);
    result.* = .{
        .name = "edit",
        .tracks = .{
            .name = "",
            .children = try allocator.dupe(Handle, &.{track}),
        },
        .maybe_metadata_map = try std.json.parseFromSliceLeaky(
            std.json.Value,
            allocator,
            "{\"own\": 1}",
            .{},
        ),
    };
    return result;
}

fn expect_rendered(
    expected: []const u8,
    content: anytype,
    options: Options,
) !void
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var out: std.Io.Writer.Allocating = .init(arena.allocator());
    if (@TypeOf(content) == *schema.Collection)
    {
        try render_collection(
            arena.allocator(),
            &out.writer,
            content,
            options,
        );
    }
    else
    {
        try render_timeline(arena.allocator(), &out.writer, content, options);
    }
    try std.testing.expectEqualStrings(expected, out.written());
}

test "hierarchy_text_render: a timeline"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const tl = try test_timeline(arena.allocator());

    try expect_rendered(
        \\Timeline: edit
        \\|
        \\+-- Stack: (tracks)
        \\    +-- Track: V1 (2 children)
        \\        +-- Clip: shot [0.00s - 2.00s] (0 - 48 @ 24 hz)
        \\        |       media: a.mov
        \\        |       markers: 1 marker(s)
        \\        |         [1] note (green) [0.50s - 1.00s]
        \\        +-- Gap: (unnamed) [0.00s - 1.00s]
        \\
        ,
        tl,
        .{ .chars = .ascii },
    );
}

test "hierarchy_text_render: a timeline with metadata"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const tl = try test_timeline(arena.allocator());

    try expect_rendered(
        \\Timeline: edit
        \\  metadata:
        \\    own: 1
        \\|
        \\+-- Stack: (tracks)
        \\    +-- Track: V1 (2 children)
        \\        +-- Clip: shot [0.00s - 2.00s] (0 - 48 @ 24 hz)
        \\        |       media: a.mov
        \\        |       metadata:
        \\        |         scene: "001"
        \\        |         takes:
        \\        |           [
        \\        |             1
        \\        |             2
        \\        |           ]
        \\        |         camera:
        \\        |           id: "A"
        \\        |       markers: 1 marker(s)
        \\        |         [1] note (green) [0.50s - 1.00s]
        \\        |             metadata:
        \\        |               true
        \\        +-- Gap: (unnamed) [0.00s - 1.00s]
        \\
        ,
        tl,
        .{ .chars = .ascii, .show_metadata = true },
    );
}

test "hierarchy_text_render: a collection"
{
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const tl = try test_timeline(allocator);

    const collection = try allocator.create(schema.Collection);
    collection.* = .{
        .name = "selects",
        .description = "picks",
        .children = try allocator.dupe(
            Handle,
            &.{ .init(tl), tl.tracks.children[0].track.children[1] },
        ),
    };
    try expect_rendered(
        \\Collection: selects
        \\  description: picks
        \\|
        \\+-- Timeline: edit
        \\|   +-- Stack: (tracks)
        \\|       +-- Track: V1 (2 children)
        \\|           +-- Clip: shot [0.00s - 2.00s] (0 - 48 @ 24 hz)
        \\|           |       media: a.mov
        \\|           |       markers: 1 marker(s)
        \\|           |         [1] note (green) [0.50s - 1.00s]
        \\|           +-- Gap: (unnamed) [0.00s - 1.00s]
        \\+-- Gap: (unnamed) [0.00s - 1.00s]
        \\
        ,
        collection,
        .{ .chars = .ascii },
    );
}
