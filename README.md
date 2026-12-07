# Wrinkles app - Robust Temporal Math V3 Prototype Project

## Contents

* `treecode`: library for encoding paths through graphs and a `BinaryTree` for
  which uses the treecodes to encode node locations
* `opentime`: low level points, intervals and affine transforms, and `Dual` for
  doing dual arithmetic/implicit differentiation.
* `curve`: structures and functions for making and manipulating linear and
  bezier splines
* `sampling`: tools for dealing with discrete spaces, particularly sets of
  either samples or sample indices.  Includes tools for transforming and
  resampling such arrays.
* `Mapping`: linear, monontonic, composable transformation functions for
  continuous transformation
* `Topology`: monotonic over their input spaces, use sets of Mappings to
  continuously project from an input space to an output space.
* `ProjectionOperator`: pairs a topology with source and destination references
  which can define discrete spaces so that you can project from a discrete
  space to another discrete space with a continuous transformation in the
  middle.
* `OpenTimelineIO`: structures to represent an editorial timeline document and
  construct a `TemporalProjectionBuilder`, An acceleration structure that
  allows quickly building projections from a complex graph.

### Structure:

```
                  `opentime 2.0`-.
                     |           |
`treecode`        `sampling`   `curve`            
      |              |        /
      |           `Topology`-'
      |              |
      |           `ProjectionOperator`
       \             |
        `---------`TemporalProjectionBuilder`
                     |
                  `OpenTimelineIO 2.0`
                     |
                  `Wrinkles-Gui-Apps*` (*other repository)
```

Tools for visualizing curves, transformations, and the temporal hierarchies of
editorial documents live in the separate
[wrinkles-gui-apps](../wrinkles-gui-apps) repo.

![Screenshot of visualizer app](app.png)

## Sample API

Example code snippet:

```zig
const otio = @import("wrinkles").opentimelineio;

pub fn main(
) !void
{
    const otio_root = try otio.read_from_file(
        allocator,
        path_to_otio_file,
    );
    defer otio_root.deinit(allocator);

    const builder = try otio.TemporalProjectionBuilder.init_from(
        allocator,
        otio_root,
    );
    defer builder.deinit(allocator);

    const root_to_child = try builder.projection_operator_to(
        allocator,
        otio_root.tracks.children[0].space_node(.media)
    );

    const clip_indices = try root_to_child.project_range_cd(
        allocator,
        .{ .start = 0, .end = 10 },
        .picture,
    );
    defer allocator.free(clip_indices);

    // ...
}
```

## Lessons/Differences to OTIO V1

* clarify that OTIO is modelling a temporally-oriented hierarchy, not a data
  model that necessarily resembles an NLE
    * in other words: Time is the domain that is handled, so model the
                      structure around time
* Transform the data, don't provide a ton of flexibility in the algorithms
  * makes the algorithms simpler and easier to use as templates for
    business-logic specific use cases
  * Magical filter functions were really difficult to implement in a way that
    covered everyone's needs.  Lets try and provide an API that makes it easy
    to write loops closer to the applications rather than in the core.
* use hierarchy rather than "has-a" to clarify temporal relationships
    * in other words, previously effects were on clips, which made it ambiguous
      how to apply their math to the math of the clip
    * Transitions were also weird, in how they reached into neighbor objects.
      Now they're explicitly wrappers around Stacks.
* Use composition rather than inheritance to build objects and interfaces.
* having hierarchy object schemas be runtime definable: juice seems not to have
  been worth the squeeze
* explicitly modelling discrete/continuous means no need for rational time
* implementing in a low level language from the ground up (zig->C) to allow
  flatter higher level language bindings
* The hierarchy is built over a handle object explicitly rather than over the
  instances directly.
* The in-memory model does not intend to 1:1 match the serialized format.
    * The ascii serialized format is a user interface.
    * The binary serialized format is there for performance and size.

### Unsupported/Unimplemented Features From OTIO v1

There are some features that we didn't include in this prototype, because they
didn't impact the deisgn or problems we were specifically solving.

* Multiple media references (left eye/right eye)
* Spatial Coordinate Systems

### Omitted from OTIO

* User-defined runtime schemas
* Metadata with arbitrary user defined schemas
* Algorithms for filtering or iterating over all the children of a timeline.

## Ideal Demonstrator Gui App 8/23

* timeline view
* topological graph node view
* curve projection demonstration app
  * pick curves to project from presets
  * edit / drag points
  * see derivatives
  * see projection result

* app that can open an existing .otio file
* visualize the presentation time-space of the top level track
* tlrender++ scrub around the track and see a render of what the composition
  looks like at that frame decorated with coordinates in the media timespaces
  and media sources for each section/clip
* raven/raven++
* topological view -- for a selection of the document, show the topological
  graph of the temporal structural, decorated with the Transformation curves
  * select two nodes to see the projection operator from one to the other

## Serializer

### OTIO v1 

* .otio - json
*   `- can have any kind of object as its top object
* ^
* .otioz 
* .otiod 

### Wrinkles Serializer

* Can read but not write OTIO (v1) json
* root nodes: .tl (timeline root) .tlc (collection root)
* formats:
    * .tla (ascii)
        * bespoke format, bespoke serializer
    * .tlb (binary)
        * currently flatbuffers, will be bespoke
    * .tlz (zip bundle / analogous to otioz)
        * uses zig std.zip to interface with zip

## ZIG REFERENCES

* [Zig Lang](https://github.com/ziglang/zig): The language homepage
* [Zig Learn](https://ziglearn.org/chapter-0/): Good starting place for a language overview
* [Language Reference](https://ziglang.org/documentation/master/): Full Language Reference
* [Stdlib Reference](https://ziglang.org/documentation/master/std/#A;std)
* [Stdlib Source](https://github.com/ziglang/zig/tree/master/lib/std): Zig stdlib is surprisingly readable and informative

## Places for demoing animated parameters on warped scopes

* properties: one time configuration of information (IE, name, temporal bounds,
  media_reference, discrete_info)
* parameters: varying data over some domain (a mapping and an embedding domain)

* lens parameters on a clip (ie an animated rack focus or aperture or something)
  * animated focus distance or aperture
* parameter that drives a wipe in a transition
* animating a 2d image space transform 
* a color correct parameter
* state of a gyroscope during capture
* mocap data
    * floats over time

## Why Is This So Complicated

* Editorial Time is Complicated
    * Sometimes Continuous, sometimes discrete
    * Even when its discrete its Complicated
        * different rates/metrics (at the very least, audio vs video)
        * audio rates can be huge, meaning even with not that much wall clock
          time numbers get enormous (ie 192khz - 1 minute of audio is already
          at index 11,520,000, 3.1 hours = max in32)
        * NTSC rates (with a 1001 denominator) mean that mixing rates can be
          difficult to represent with integer rationals
    * Even when its continuous its Complicated
        * Because typically pictures are not resampled, precision is important
        * Audio rates mean that increments can be tiny but still go for large
          ranges
        * when dealing with the media a frame index integer is generally what
          is desired
    * Deformations can be non-linear
        * Bezier curve-based transformations for speed ramps
        * F,M,L type presentations in dailies
        * pulldowns/pullups for going between NTSC and non-NTSC rates
    * Animated parameters are often driven off of time, meaning that time warps
      need to also warp 
* What does OTIO do
    * Uses "RationalTime" - a double value over a double rate.
        * some smarts but used in a handwavvy "both continuous and discrete"
          sort of way
    * Doesn't deal with non-linear transformations
    * Cannot project ranges or points under warp
* What do we propose
    * Join discrete and continuous math via sampling theory

## OTIO V2 Features Present

* Including all the stuff
    * Topologies
    * Curves
    * Binary tree
    * Treecode
    * Markers
    * Metadata
    * Etc.
* Serialization
    * Ascii: .tla, .tlca
    * Binary: .tlb, tlcb
    * Converter from latest .otio (read, not write)
    * Z file: .TLZ (has variants where the playlist is in TLA or TLB,
      analogous to .otioz
* Tooling
    * otiocat
    * otio_space_visualizer (in wrinkles-gui-apps)
    * otio_hierarchy_view
    * Raven hacked up port that runs against the c++ binding (~/workspace/raven_wrinkles)
* Language Bindings
    * C
    * C++ (real shaky)
    * Python
    * OTIO V1 Adapter Plugin (to and from .tl* and .tlc* files)
        * **S** could streamline the build so that pip install gives you a
          whole wrinkles installation in your python environment including
          the adapter plugin. ( ~/workspace/otio_wrinkles_adapter/ )
* Omissions
    * Metadata is not reified into a type
    * No algorithms.  No flattening, no filtering, no searching, no
      iterating.
        * **S** For this I think what I would do is include the simplest,
          dumbest possible version of these algorithms rather that try and
          be super batteries included.  The batteries cloud the simplicity
          of the algorithm and make it harder for someone to make the right
          loop for THEM.
    * Multiple media references
    * Muting or activation for gaps
    * Spatial Coordinate Systems
* Big decisions
    * Serialization
        * versioned at the root instead of at the leaf (IE no
          `CORE_SCHEMA_MAP`)
        * Formats explicitly specify either a collection (.tlc) or a
          timeline (.tla) as a root object of the serialization
        * Metadata is serialized separated from the objects for performance
    * No runtime definable schemas in the hierarchy, explicit types
    * No plugins
    * Compiled language first (IE zig first, not python first)

## TODO List

Todo list is available here: [TODO.md](TODO.md)

## References

[^1]: [Ordinate Precision Research](https://github.com/ssteinbach/ordinate_precision_research)
