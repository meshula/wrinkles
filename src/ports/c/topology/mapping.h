// mapping.h - C17 port of Wrinkles topology mapping primitives
//
// A Mapping maps points from an input 1D space to an output 1D space:
//   - empty: no value maps in its defined range (used for gaps)
//   - affine: an AFFINE_TRANSFORM_1D over input bounds
//   - linear monotonic: piecewise linear over monotonic knots
//
// Projection results distinguish success values/intervals from
// out-of-bounds, explicit gaps, and invalid states. The C mapping API is the
// foundation for LabMultiverse temporal-space projections.
//
// Ownership: create/clone functions return heap handles owned by the caller
// and released with matching *_destroy(..., allocator) using the same
// allocator that created them. No hidden global state is used.

#pragma once

#include "../opentime/opentime.h"
#include "../curve/control_point.h"

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WrAllocator {
    void* ctx;
    void* (*alloc)(void* ctx, size_t size);
    void (*free)(void* ctx, void* ptr);
} WrAllocator;

// malloc/free-backed allocator.
WrAllocator wr_allocator_default(void);

static inline void* wr_allocator_alloc(WrAllocator alloc, size_t size) {
    if (!alloc.alloc) return NULL;
    return alloc.alloc(alloc.ctx, size);
}

static inline void wr_allocator_free(WrAllocator alloc, void* ptr) {
    if (ptr && alloc.free) alloc.free(alloc.ctx, ptr);
}

typedef enum WrStatus {
    WR_STATUS_OK = 0,
    WR_STATUS_INVALID_ARGUMENT,
    WR_STATUS_NO_MEMORY,
    WR_STATUS_INVALID_MAPPING,
    WR_STATUS_OUT_OF_BOUNDS,
    WR_STATUS_GAP
} WrStatus;

typedef enum WrMappingKind {
    WR_MAPPING_EMPTY = 0,
    WR_MAPPING_AFFINE,
    WR_MAPPING_LINEAR
} WrMappingKind;

typedef struct Mapping Mapping;

//-----------------------------------------------------------------------------
// Construction / lifecycle
//-----------------------------------------------------------------------------

// Empty mapping/gap over a defined input range.
Mapping* mapping_empty_create(WrAllocator alloc, ContinuousInterval defined_range);

// Affine mapping over input_bounds (output = input * scale + offset).
// A zero scale is allowed and represents a constant (flat) mapping.
Mapping* mapping_affine_create(WrAllocator alloc,
                               ContinuousInterval input_bounds,
                               AffineTransform1D xform);

// Piecewise-linear mapping from knots. Inputs must be finite and strictly
// increasing; outputs must be finite and globally monotonic (all
// non-decreasing or all non-increasing, flat segments allowed). A single knot
// defines an instant mapping. Returns NULL on invalid input/OOM.
Mapping* mapping_linear_create(WrAllocator alloc,
                               const ControlPoint* knots,
                               size_t knot_count);

Mapping* mapping_clone(const Mapping* self, WrAllocator alloc);
void mapping_destroy(Mapping* self, WrAllocator alloc);

//-----------------------------------------------------------------------------
// Inspection / evaluation
//-----------------------------------------------------------------------------

WrMappingKind mapping_kind(const Mapping* self);

// Inclusive input/output bounds as used by the C mapping API.
// Returns false only for invalid handles/empty data where no bounds exist.
bool mapping_input_bounds(const Mapping* self, ContinuousInterval* out_bounds);
bool mapping_output_bounds(const Mapping* self, ContinuousInterval* out_bounds);

// Forward projection of one input ordinate.
// Accepted inputs lie in inclusive input bounds. Returns success_ordinate,
// success_interval (for future flat-range forms), out_of_bounds, gap, or
// invalid.
ProjectionResult mapping_project(const Mapping* self, Ordinate input);

// Inverse projection of one output ordinate.
// Returns success_ordinate for a unique preimage, success_interval for a flat
// plateau/preimage range, out_of_bounds, gap, or invalid.
ProjectionResult mapping_project_inverse(const Mapping* self, Ordinate output);

// Compose a2b then b2c over the intersection of a2b's output space and b2c's
// input space. Returns a new mapping (possibly an empty mapping when no
// values intersect). On failure returns NULL and sets *status when non-NULL.
Mapping* mapping_join(const Mapping* a2b,
                      const Mapping* b2c,
                      WrAllocator alloc,
                      WrStatus* status);

//-----------------------------------------------------------------------------
// Inline ProjectionResult helpers (complements opentime)
//-----------------------------------------------------------------------------

static inline bool projection_result_is_success(ProjectionResult result) {
    return result.type == PROJECTION_RESULT_SUCCESS_ORDINATE ||
           result.type == PROJECTION_RESULT_SUCCESS_INTERVAL;
}

static inline bool projection_result_as_interval(ProjectionResult result,
                                                 ContinuousInterval* out) {
    if (result.type == PROJECTION_RESULT_SUCCESS_INTERVAL) {
        *out = result.data.interval;
        return true;
    }
    if (result.type == PROJECTION_RESULT_SUCCESS_ORDINATE) {
        out->start = result.data.ordinate;
        out->end = result.data.ordinate;
        return true;
    }
    return false;
}

#ifdef __cplusplus
}
#endif
