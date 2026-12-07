
## Todo List 11/14/25

* Big items
    * Visualizer second pass (better handling of discrete spaces, organization,
      muting/the full hierarchy
        * curve visualizer program 2.0
    * Serialization/interop with v1
    * python test

* [x] Transition Schema
    * [x] Add type
    * **HOLD**
        * [ ] Animated parameter for amount [0, 1)
        * [ ] add a boundary to the transition
* [x] discrete space description
    * [x] Clip specification
    * [x] description of bounds in either Continuous or Discrete space
* [ ] OTIO 2.0 file format
    * [ ] Serialization schema
    * [x] serialize the `schema` structs directly (no intermediate types)
    * [ ] Schema updating
    * [ ] v1 -> v2 translator python script
    * [x] don't need a rational time based format anymore
    * [x] expressing points/ranges discrete/continuously
    * [x] describing discrete spaces
    * [ ] Warp Schema: multi segment bezier / pt-tangent form
    * [ ] curve library: b-spline
* [ ] visualizer second pass
    * [ ] top down rewrite based on which kind of projection to present (rather
          than all at once)
    * [ ] Allow using regular file reads when building natively for large input
          files
    * [ ] Normalized view that sorts by track and normalizes output range 0-1
          for each leaf
    * [ ] performance pass
        * [x] option to only show discrete space under mouse
        * [x] detect large timelines and default ^ to on for large timelines
    * [ ] UI to represent tracks?
        * [ ] raven-lite. would be nice to confirm the view for the feature
              timeline (feels like there is an offset in there?)
    * [ ] add ALL nodes to the table instead of just terminal spaces
      * [ ] allow controlling visibility from intermediate (non-plotted) scopes
      * [ ] optionally plot intermediate scopes
    * [ ] add visibility controls over the hierarchy
* [ ] code cleanup pass on projection_builder
* [x] C++ test API
* [x] Python test API (ziggy-pydust)
* [ ] project_*_cd should return an optional instead of an error?
* [ ] ProjectionBuilder second pass
    * [ ] building a projection operator should not require allocation from a
          builder -- see projection_operator_to_index_cached
    * [ ] mark construction as being done (or separate construction into a
          function?) so that slices can be stored explicitly rather than MAL
    * [ ] Arena-ify the lifetime of the cache?
    * [ ] note that lifetimes of topologies from the cache (and in general,
          from the builder) are owned by the builder, not the caller
    * [ ] ...maybe add _leaky functions to return memory owned by the caller?
* [x] remove defaults for prescribed initializers 
    * [x] ControlPoint
* [ ] NTSC example
* [ ]  what if not beziers internally but instead b-splines with bezier
        interfaces
* [ ] look for tests that are manually comparing interval endpoints and just
      compare the entire (optional) interval

## Todo List (10/9/25)

* [x] optimize generating the ProjectionOperatorMap for large otio files
* [x] Can Projection Operator go away?
* [x] Can the Projection Operator map get melded in with Topology, omitting 
      both the Projection Operator and Operator Map?
* [ ] Raven recode against this tooling?
* [ ] serialize OTIO Files for round tripping?
* [ ] schema updater app?

## Todo List (11/6/24)

* [x] add build variable for debug messages
* [x] prune existing debug messages out
* [x] clean up how graphviz is found
* [x] decompose opentimelineio.zig into a library w/ multiple modules
* [x] boil time out of opentime (hm might need to rename this library) —
    * [x] particularly ContinuousTimeInterval->ContinuousInterval
    * [x] opentime
* [x] and the rest of the library (notably sampling.zig)
    * [x] sampling
    * [x] ripple out into the c library too
* [x] fold DiscreteDatasourceIndexGenerator into Sampling
    * [x] -> SignalIndexGenerator
    * [x] add more functionality to the DiscreteDatasourceIndexGenerator so that
    * [x] build out into the otio layer too
* [x] rename “time_topology” build unit to “topology”
* [x] `PhaseOrdinate` (or some other means of accurately handling integers over
  rates changing)
    * [x] confirm that this is really better than an `f64` or `f128`
    * ... it isn't, see: [https://github.com/ssteinbach/ordinate_precision_research](https://github.com/ssteinbach/ordinate_precision_research)
* [ ] 0.5 offset todo in sampling
* [ ] thread the "domain" idea out to the discrete spaces, so you can
      define on the timeline a discrete info per domain (ie 24 for picture
      48000 for sound)
* [ ] handle non-integer rates (ie 1000/1001 rates) in the sample rate
* [ ] review the high level tests and make sure they’re covering all the stuff
  in the slides
    * [ ] factor out the code that builds the timelines into a couple
          prototypical timelines, then the tests can operate on those structures
          and make the tests a bit more readable/direct
* [ ] write the slide examples in C
* [ ] handle/test cases where projection results in multiple solutions (maybe
  because inversion creates multiple concurrent topologies?)
* [ ] add a catmull-rom basis function
* [ ] zbez library specific for bezier?
     * [ ] remove the two point/three point approximations and simplify the
           curve library
     * [ ] export bezier code into a zbez library that can be freestanding
* [ ] finish parameterizing the sampling library on type, like the curve
  library
     * ie index_at_time -> output_index_at_input_ordinate
     * [ ] handle acyclical sampling as well (variable bitrate data, held
           frames, etc).?
* [ ] do a scan to make sure that `opentime.Ordinate` is used in place of f32
  directly
* [ ] integrate inside of raven

## TODO 1/17/2026

* [x] SampleIndex should be a signed integer, not a usize. -> check to make
      sure if this feature is necessary or desired, or should be handled by a
      higher level thing (the discrete space partition)
* [ ] Joshs' composition objects (generic stack/track thingy)
* [ ] land serialization in main (IE review and land all the code that is in
      flight on that branch serialization)
    * [x] add metadata_map to runtime types (not just serializable types)
        * [x] otio.schema.Clip
        * [x] other types?
    * [x] removed unused functions
    * [ ] remove unused binaries
    * [x] update references to .ziggy files to refer to .tla
    * [x] clean up gitignore
    * [x] Serialization gets wrapped up into a library
        * [x] serialization.zig -> serialization/ascii.zig
        * [x] binary_serialization_flatbufs.zig -> serialization/binary.zig
        * [x] serialization schemas -> source tree
    * [x] rearrange
        * [x] remove .ziggy files
        * [x] language bindings -> bindings directory
    * [ ] style pass
    * [x] figure out where the ERROR CONVERTING messages come from
    * [x] C++ binaries need to be portable - fix the rpath issue
    * [x] refactor C++ build portion of build.zig into a cleaner state
    * [x] confirm that the python bindings are not impacted by the relocatable
          issue
    * [ ] update the raven-wrinkles project
    * [x] add a FileFormat struct that maps formats to extensions and
          serializers/deserializers.
        * [x] Maybe another way to put this is to reorganize the Serializer
              library to have a clearer top down structure.  An Adapter[] which 
              has a number of structs that know what the features of each
              supported format is.
    * [ ] specifically look for string matching to convert to enums and clean
          that up
    * [x] optional strings can just be empty strings unless there is a
          meaningful difference.
    * [x] store metdata with a hash... doesn't need to be a hash string though (ascii.zig:963)
    * [ ] preserve whether the user wants the bounds in continuous or discrete
          bounds, not with the heuristic on whether there is a discrete 
          partition or not
    * [ ] serializer/optional/type conversion functions can probably be
          collapsed
    * [ ] double check v0 -> v1 translation in ascii.zig
* [x] Update the adapter to make sure its Read and Write, integrate into
      project
* [ ] a treecode (treecode.clone) test fails on --release=fast but no other
      mode?
* [ ] ImageSequenceReference: currently only a frame step of 1 is supported
* [x] a second pass over sampling index type - when can it be signed vs. unsigned?

* USD + OTIO (where clips point at USD files, render out a playblast)
* Wrinkles MCP

## TODO 9/21/2026

* [ ] Review/rebuild the serialization library
* [ ] specification
* [ ] Look at the example programs and potentially clean them up
    * [x] add a discrete output to otio_hierarchy_view
    * [ ] name programs with - instead of _
* [ ] projecting into an attribute space
    * [ ] serialization
    * [ ] api

