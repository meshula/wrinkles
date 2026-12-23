// curve_lib.h - Main entry point for curve library
// Ported from src/curve/root.zig

#pragma once

#include "control_point.h"
#include "epsilon.h"
#include "bezier_math.h"
#include "linear_curve.h"
#include "bezier_curve.h"

// Note: JSON I/O and the full Zig test_segment_projection parity suite are not
// part of this C port. Use topology/mapping.h for bounds-checked temporal
// projections rather than raw curve evaluation helpers.
