# Wrinkles C Port (C17)

C17 ports of the Wrinkles temporal foundations used by LabMultiverse and the
path/music kernels. The Zig implementation under `src/` remains authoritative
for semantics; the C layer provides a stable, consumable ABI/header surface.

## Modules

| Library target | Headers | Contents |
| --- | --- | --- |
| `opentime` (INTERFACE) | `<opentime/opentime.h>` | `Ordinate`, `ContinuousInterval`, `AffineTransform1D`, `ProjectionResult` (success ordinate/interval + `OUT_OF_BOUNDS`, `GAP`, `INVALID`), lerp/invlerp, dual numbers, epsilon/util |
| `curve` (INTERFACE) | `<curve/curve_lib.h>` | control points, Bezier math/segments/curves, linear curves and monotonic linear knots |
| `topology` (STATIC) | `<topology/topology_lib.h>` | `Mapping` (empty, affine, piecewise-linear monotonic), `Topology`, forward/inverse projection, bounds, gap/out-of-bounds/invalid results, join/composition |
| `treecode` (INTERFACE) | `<treecode/treecode_lib.h>` | treecode path encoding and binary tree |
| `hodographs` (STATIC) | `<hodographs/hodographs.h>` | Bezier hodograph helpers (used by curve internals) |
| `wrinkles_c` (INTERFACE) | `<wrinkles_c.h>` | umbrella target/header; exported as `Wrinkles::c` via the CMake package |

All headers compile as C17 and C++17. Allocation is explicit through
`WrAllocator` (`wr_allocator_default()` for malloc/free); no hidden global state
is used by the temporal projection API.

## Build, test, install

```sh
cmake -S src/ports/c -B build/c-port -DCMAKE_BUILD_TYPE=Release
cmake --build build/c-port -j4
ctest --test-dir build/c-port --output-on-failure
cmake --install build/c-port --prefix /path/to/prefix
```

The build registers 13 CTest executables: C/C++ umbrella consumer smoke tests,
opentime/curve/treecode tests, and mapping/topology conformance tests. The
component tests compile with strict warnings-as-errors where configured.

## Consuming the CMake package

```cmake
find_package(Wrinkles CONFIG REQUIRED
    PATHS "/path/to/prefix/lib/cmake/Wrinkles" NO_DEFAULT_PATH)

add_executable(app main.c)
target_link_libraries(app PRIVATE Wrinkles::c)   # or Wrinkles::topology, etc.
```

```c
#include <wrinkles_c.h>

WrAllocator alloc = wr_allocator_default();
ControlPoint knots[2] = {
    control_point_init(0.0, 0.0),
    control_point_init(10.0, 20.0),
};
Mapping* m = mapping_linear_create(alloc, knots, 2);
ProjectionResult r = mapping_project(m, ordinate_init(5.0)); // -> 10.0
mapping_destroy(m, alloc);
```

## Mapping/topology contract

- Inputs/outputs are f64 `Ordinate` values over Wrinkles right-open continuous
  intervals; the C mapping API accepts inclusive projection bounds/endpoints so
  boundary queries are total for authored mappings.
- `mapping_project` / `topology_project` return
  `PROJECTION_RESULT_SUCCESS_ORDINATE`, `SUCCESS_INTERVAL`, `OUT_OF_BOUNDS`,
  `GAP`, or `INVALID`.
- `mapping_project_inverse` returns a point (`SUCCESS_ORDINATE`) or plateau/
  preimage range (`SUCCESS_INTERVAL`); `topology_project_inverse` returns a
  sorted, deduplicated `ProjectionEntryList` with both point and interval
  candidates (requiring `projection_entry_list_free`).
- Empty mappings and uncovered holes inside a topology's bounds project as
  `GAP`; positions outside overall bounds project as `OUT_OF_BOUNDS`.
- `mapping_linear_create` requires finite knots with strictly increasing inputs
  and globally monotonic outputs (non-decreasing or non-increasing, flats
  allowed). `topology_linear_create` splits non-monotonic piecewise-linear
  curves at direction changes into monotonic mappings.
- `mapping_join` / `topology_join` compose through intersecting middle-space
  ranges; disjoint/empty inputs produce empty mappings/topologies.

### Zig reference mapping and recorded divergences

- Authoritative Zig files: `src/opentime/*`, `src/curve/{control_point,
  epsilon,bezier_math,linear_curve,bezier_curve}.zig`,
  `src/topology/{root,mapping,mapping_affine,mapping_curve_linear,
  mapping_empty,topology}.zig`.
- **Corrected inverse:** Zig `MappingAffine.project_instantaneous_cc_inv`
  currently applies the forward transform instead of the inverse. The C port
  implements the mathematically correct affine inverse
  (`mapping_project_inverse`) and tests it explicitly (positive, negative, zero
  scale).
- `ProjectionResult` is extended with `GAP` and `INVALID` result kinds beyond
  the Zig three-way union so callers can distinguish gaps from out-of-bounds
  and malformed states.
- Raw C curve evaluation helpers (`linear_curve_monotonic_*`) remain simple
  interpolation helpers with fallbacks; the topology/mapping layer adds the
  bounds-checked, flat/inverse-aware projection contract on top.
- Deferred/not part of this C port: `timecode`, `sampling`, OTIO
  schema/projection builder/serialization, curve JSON I/O and full segment
  projection parity, Bezier topology construction, and topology trim/split/
  inverted-map authoring.

## Layout

```
src/ports/c/
  CMakeLists.txt          # package/install/export + consumer tests
  wrinkles_c.h            # umbrella header
  opentime/               # headers, tests
  curve/                  # headers, tests
  topology/               # mapping.h/.c, topology.h/.c, tests
  treecode/               # headers, tests
  hodographs/             # header/.c
```
