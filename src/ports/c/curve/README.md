# Curve C Port (C17)

C17 port of Wrinkles' curve primitives. This is a header-only companion to the
`opentime` and `hodographs` ports.

## Status

Implemented and tested (64 `TEST(...)` cases across 4 CTest executables):

- `control_point.h` — 2D `ControlPoint` / `Dual_CP` arithmetic and geometry
- `epsilon.h` — curve epsilon constant
- `bezier_math.h` — interpolation helpers, de Casteljau reductions, Bezier
  evaluation, `findU`, dual variants
- `linear_curve.h` — piecewise-linear curves and `LinearCurve_Monotonic`
  (knots, extents, forward/inverse interpolation, cloning)
- `bezier_curve.h` — Bezier segments/curves: evaluation, extents, critical
  point splitting, linearization, projection, trimming/splitting
- `curve_lib.h` — umbrella header for these modules

Not ported (deferred; see `src/ports/c/README.md`): JSON read/write helpers,
full `test_segment_projection` parity, and higher-level curve authoring.

## Build and test

The curve tests run as part of the Wrinkles C port CMake project:

```sh
cmake -S src/ports/c -B build/c-port -DCMAKE_BUILD_TYPE=Release
cmake --build build/c-port -j4
ctest --test-dir build/c-port --output-on-failure -R 'curve|control_point|bezier|linear'
```

Or configure this directory standalone:

```sh
cmake -S src/ports/c/curve -B build/curve-c
cmake --build build/curve-c
ctest --test-dir build/curve-c --output-on-failure
```

## Notes

- `LinearCurve_Monotonic` is the curve layer used by
  `topology/mapping.h` `mapping_linear_create`; projection bounds, gaps, flat
  intervals, and inverse ranges are defined by the topology/mapping API, not by
  the raw curve interpolation helpers.
- The public headers compile from C17 and C++17 and can also be used through
  the `Wrinkles::curve` / `Wrinkles::c` CMake package targets.
