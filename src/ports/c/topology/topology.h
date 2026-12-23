// topology.h - C17 port of Wrinkles Topology
//
// A Topology is an ordered sequence of monotonic Mappings over a continuous
// input space. Gaps are represented by uncovered input intervals or implicit
// empty mappings and project as PROJECTION_RESULT_GAP when inside the
// topology's overall bounds; inputs outside its bounds project as
// out_of_bounds.
//
// Inverse projection returns all candidate input ordinates/ranges (a fold or
// flat mapping can have multiple/interval preimages).

#pragma once

#include "mapping.h"
#include "../opentime/opentime.h"

#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct Topology Topology;

typedef struct ProjectionEntry {
    bool is_interval;
    Ordinate ordinate;             // valid when !is_interval
    ContinuousInterval interval;   // valid when is_interval
} ProjectionEntry;

typedef struct ProjectionEntryList {
    ProjectionEntry* entries;
    size_t count;
    size_t capacity;
} ProjectionEntryList;

static inline void projection_entry_list_init(ProjectionEntryList* list) {
    list->entries = NULL;
    list->count = 0;
    list->capacity = 0;
}

// Free list storage with the same allocator used by topology_project_inverse.
void projection_entry_list_free(ProjectionEntryList* list, WrAllocator alloc);

//-----------------------------------------------------------------------------
// Construction / lifecycle
//-----------------------------------------------------------------------------

// Empty topology (no mappings; projects as out_of_bounds).
Topology* topology_empty_create(WrAllocator alloc);

// Identity topology over range.
Topology* topology_identity_create(WrAllocator alloc, ContinuousInterval range);

// Single affine mapping topology over input_bounds.
Topology* topology_affine_create(WrAllocator alloc,
                                 ContinuousInterval input_bounds,
                                 AffineTransform1D xform);

// Topology from a piecewise-linear curve defined by knots. Non-monotonic
// curves are split at direction changes into monotonic mappings; input knots
// must be finite and strictly increasing. Returns NULL on invalid input/OOM.
Topology* topology_linear_create(WrAllocator alloc,
                                 const ControlPoint* knots,
                                 size_t knot_count);

Topology* topology_clone(const Topology* self, WrAllocator alloc);
void topology_destroy(Topology* self, WrAllocator alloc);

// Append a clone of mapping to the topology (allows authoring/join results
// with explicit gaps or multiple mappings). Returns false on invalid arg/OOM.
bool topology_add_mapping(Topology* self, const Mapping* mapping, WrAllocator alloc);

//-----------------------------------------------------------------------------
// Inspection / evaluation
//-----------------------------------------------------------------------------

// Overall bounds across mappings (first input start -> last input end).
// Returns false for an empty topology.
bool topology_input_bounds(const Topology* self, ContinuousInterval* out_bounds);
bool topology_output_bounds(const Topology* self, ContinuousInterval* out_bounds);

size_t topology_mapping_count(const Topology* self);
// Borrowed pointer; valid until topology is destroyed/mutated.
const Mapping* topology_mapping_at(const Topology* self, size_t index);

// Forward projection: accepts inputs in inclusive overall bounds; returns
// success_ordinate/success_interval, gap when in bounds but uncovered by a
// mapping, out_of_bounds outside bounds, or invalid.
ProjectionResult topology_project(const Topology* self, Ordinate input);

// Inverse projection: emits sorted, deduplicated candidate entries in *out
// (must be initialized with projection_entry_list_init and freed with
// projection_entry_list_free using the same allocator). Returns:
//   WR_STATUS_OK             candidates emitted (count > 0)
//   WR_STATUS_OUT_OF_BOUNDS  output outside topology output bounds
//   WR_STATUS_GAP            output within bounds but no preimage in gaps
//   WR_STATUS_INVALID_ARGUMENT / WR_STATUS_NO_MEMORY
WrStatus topology_project_inverse(const Topology* self,
                                  Ordinate output,
                                  ProjectionEntryList* out,
                                  WrAllocator alloc);

// Join topologies a2b then b2c via their common space (composition over
// intersecting mapped regions). Returns an empty topology when nothing
// intersects; returns NULL on invalid input/OOM and sets *status when non-NULL.
Topology* topology_join(const Topology* a2b,
                        const Topology* b2c,
                        WrAllocator alloc,
                        WrStatus* status);

#ifdef __cplusplus
}
#endif
