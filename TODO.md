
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

