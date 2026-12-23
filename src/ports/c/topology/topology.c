// topology.c - C17 implementation of Wrinkles Topology

#include "topology.h"
#include "../curve/control_point.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

struct Topology {
    Mapping** mappings;
    size_t count;
};

static bool allocator_valid(WrAllocator alloc) {
    return alloc.alloc != NULL && alloc.free != NULL;
}

static bool interval_bounds_valid(ContinuousInterval i) {
    if (isnan(i.start.v) || isnan(i.end.v)) return false;
    return i.start.v <= i.end.v;
}

static bool point_in_closed_with_tolerance(Ordinate x, ContinuousInterval i) {
    if (isnan(x.v)) return false;
    double scale = fmax(1.0, fmax(fabs(i.start.v), fabs(i.end.v)));
    double eps = 1e-12 * scale;
    return x.v >= i.start.v - eps && x.v <= i.end.v + eps;
}

static bool interval_intersection_closed(ContinuousInterval a,
                                         ContinuousInterval b,
                                         ContinuousInterval* out) {
    double start = fmax(a.start.v, b.start.v);
    double end = fmin(a.end.v, b.end.v);
    if (start > end) return false;
    out->start = ordinate_init(start);
    out->end = ordinate_init(end);
    return true;
}

static bool values_nearly_equal(double a, double b) {
    double scale = fmax(1.0, fmax(fabs(a), fabs(b)));
    return fabs(a - b) <= 1e-12 * scale;
}

void projection_entry_list_free(ProjectionEntryList* list, WrAllocator alloc) {
    if (!list) return;
    if (list->entries) wr_allocator_free(alloc, list->entries);
    list->entries = NULL;
    list->count = 0;
    list->capacity = 0;
}

static bool entry_list_push(ProjectionEntryList* list,
                            ProjectionEntry entry,
                            WrAllocator alloc) {
    if (list->count == list->capacity) {
        size_t new_cap = list->capacity ? list->capacity * 2 : 8;
        ProjectionEntry* new_entries = (ProjectionEntry*)wr_allocator_alloc(
            alloc, new_cap * sizeof(ProjectionEntry));
        if (!new_entries) return false;
        for (size_t i = 0; i < list->count; ++i) new_entries[i] = list->entries[i];
        if (list->entries) wr_allocator_free(alloc, list->entries);
        list->entries = new_entries;
        list->capacity = new_cap;
    }
    list->entries[list->count++] = entry;
    return true;
}

static Topology* topology_alloc_empty(WrAllocator alloc) {
    Topology* t = (Topology*)wr_allocator_alloc(alloc, sizeof(Topology));
    if (!t) return NULL;
    t->mappings = NULL;
    t->count = 0;
    return t;
}

static bool topology_push_mapping(Topology* self,
                                  Mapping* mapping,
                                  WrAllocator alloc) {
    Mapping** new_maps = (Mapping**)wr_allocator_alloc(
        alloc, (self->count + 1) * sizeof(Mapping*));
    if (!new_maps) return false;
    for (size_t i = 0; i < self->count; ++i) new_maps[i] = self->mappings[i];
    new_maps[self->count] = mapping;
    if (self->mappings) wr_allocator_free(alloc, self->mappings);
    self->mappings = new_maps;
    self->count++;
    return true;
}

static bool push_or_destroy(Topology* self, Mapping* m, WrAllocator alloc) {
    if (!m) return false;
    if (!topology_push_mapping(self, m, alloc)) {
        mapping_destroy(m, alloc);
        return false;
    }
    return true;
}

Topology* topology_empty_create(WrAllocator alloc) {
    if (!allocator_valid(alloc)) return NULL;
    return topology_alloc_empty(alloc);
}

Topology* topology_identity_create(WrAllocator alloc, ContinuousInterval range) {
    if (!allocator_valid(alloc) || !interval_bounds_valid(range)) return NULL;
    Topology* t = topology_alloc_empty(alloc);
    if (!t) return NULL;
    Mapping* m = mapping_affine_create(alloc, range, AFFINE_TRANSFORM_1D_IDENTITY);
    if (!push_or_destroy(t, m, alloc)) {
        topology_destroy(t, alloc);
        return NULL;
    }
    return t;
}

Topology* topology_affine_create(WrAllocator alloc,
                                 ContinuousInterval input_bounds,
                                 AffineTransform1D xform) {
    if (!allocator_valid(alloc) || !interval_bounds_valid(input_bounds)) return NULL;
    Topology* t = topology_alloc_empty(alloc);
    if (!t) return NULL;
    Mapping* m = mapping_affine_create(alloc, input_bounds, xform);
    if (!push_or_destroy(t, m, alloc)) {
        topology_destroy(t, alloc);
        return NULL;
    }
    return t;
}

Topology* topology_linear_create(WrAllocator alloc,
                                 const ControlPoint* knots,
                                 size_t knot_count) {
    if (!allocator_valid(alloc)) return NULL;
    if (knot_count == 0) return topology_empty_create(alloc);
    if (!knots) return NULL;

    for (size_t i = 0; i < knot_count; ++i) {
        if (!isfinite(knots[i].in.v) || !isfinite(knots[i].out.v)) return NULL;
        if (i > 0 && !(knots[i - 1].in.v < knots[i].in.v)) return NULL;
    }

    Topology* t = topology_alloc_empty(alloc);
    if (!t) return NULL;

    if (knot_count == 1) {
        Mapping* m = mapping_linear_create(alloc, knots, 1);
        if (!push_or_destroy(t, m, alloc)) {
            topology_destroy(t, alloc);
            return NULL;
        }
        return t;
    }

    ControlPoint* run = (ControlPoint*)wr_allocator_alloc(
        alloc, knot_count * sizeof(ControlPoint));
    if (!run) {
        topology_destroy(t, alloc);
        return NULL;
    }

    size_t run_count = 1;
    run[0] = knots[0];
    int direction = 0; // 0 flat/undetermined, +1 rising, -1 falling

    for (size_t i = 0; i + 1 < knot_count; ++i) {
        double d = knots[i + 1].out.v - knots[i].out.v;
        int sign = (d > 0.0) ? 1 : (d < 0.0 ? -1 : 0);

        if (sign != 0 && direction != 0 && sign != direction) {
            // Close current monotonic run at knot i and start a new one there.
            Mapping* m = mapping_linear_create(alloc, run, run_count);
            if (!push_or_destroy(t, m, alloc)) {
                wr_allocator_free(alloc, run);
                topology_destroy(t, alloc);
                return NULL;
            }
            run_count = 2;
            run[0] = knots[i];
            run[1] = knots[i + 1];
            direction = sign;
        } else {
            if (sign != 0 && direction == 0) direction = sign;
            run[run_count++] = knots[i + 1];
        }
    }

    Mapping* final_m = mapping_linear_create(alloc, run, run_count);
    wr_allocator_free(alloc, run);
    if (!push_or_destroy(t, final_m, alloc)) {
        topology_destroy(t, alloc);
        return NULL;
    }
    return t;
}

Topology* topology_clone(const Topology* self, WrAllocator alloc) {
    if (!self || !allocator_valid(alloc)) return NULL;
    Topology* t = topology_alloc_empty(alloc);
    if (!t) return NULL;
    for (size_t i = 0; i < self->count; ++i) {
        Mapping* m = mapping_clone(self->mappings[i], alloc);
        if (!push_or_destroy(t, m, alloc)) {
            topology_destroy(t, alloc);
            return NULL;
        }
    }
    return t;
}

void topology_destroy(Topology* self, WrAllocator alloc) {
    if (!self) return;
    for (size_t i = 0; i < self->count; ++i) {
        mapping_destroy(self->mappings[i], alloc);
    }
    if (self->mappings) wr_allocator_free(alloc, self->mappings);
    wr_allocator_free(alloc, self);
}

bool topology_add_mapping(Topology* self, const Mapping* mapping, WrAllocator alloc) {
    if (!self || !mapping || !allocator_valid(alloc)) return false;
    Mapping* copy = mapping_clone(mapping, alloc);
    if (!copy) return false;
    if (!topology_push_mapping(self, copy, alloc)) {
        mapping_destroy(copy, alloc);
        return false;
    }
    return true;
}

bool topology_input_bounds(const Topology* self, ContinuousInterval* out_bounds) {
    if (!self || !out_bounds || self->count == 0) return false;
    ContinuousInterval first, last;
    if (!mapping_input_bounds(self->mappings[0], &first)) return false;
    if (!mapping_input_bounds(self->mappings[self->count - 1], &last)) return false;
    out_bounds->start = first.start;
    out_bounds->end = last.end;
    if (out_bounds->start.v > out_bounds->end.v) return false;
    return true;
}

bool topology_output_bounds(const Topology* self, ContinuousInterval* out_bounds) {
    if (!self || !out_bounds) return false;
    bool have = false;
    double lo = 0.0, hi = 0.0;
    for (size_t i = 0; i < self->count; ++i) {
        const Mapping* m = self->mappings[i];
        if (!m || mapping_kind(m) == WR_MAPPING_EMPTY) continue;
        ContinuousInterval b;
        if (!mapping_output_bounds(m, &b)) continue;
        double start = b.start.v <= b.end.v ? b.start.v : b.end.v;
        double end = b.start.v <= b.end.v ? b.end.v : b.start.v;
        if (!have) {
            lo = start;
            hi = end;
            have = true;
        } else {
            if (start < lo) lo = start;
            if (end > hi) hi = end;
        }
    }
    if (!have) return false;
    out_bounds->start = ordinate_init(lo);
    out_bounds->end = ordinate_init(hi);
    return true;
}

size_t topology_mapping_count(const Topology* self) {
    return self ? self->count : 0;
}

const Mapping* topology_mapping_at(const Topology* self, size_t index) {
    if (!self || index >= self->count) return NULL;
    return self->mappings[index];
}

ProjectionResult topology_project(const Topology* self, Ordinate input) {
    if (!self || isnan(input.v)) return projection_result_invalid();
    if (self->count == 0) return projection_result_out_of_bounds();

    ContinuousInterval ib;
    if (!topology_input_bounds(self, &ib)) return projection_result_invalid();
    if (!point_in_closed_with_tolerance(input, ib)) {
        return projection_result_out_of_bounds();
    }

    for (size_t i = 0; i < self->count; ++i) {
        const Mapping* m = self->mappings[i];
        if (!m) return projection_result_invalid();
        ProjectionResult r = mapping_project(m, input);
        if (r.type == PROJECTION_RESULT_SUCCESS_ORDINATE ||
            r.type == PROJECTION_RESULT_SUCCESS_INTERVAL) {
            return r;
        }
        if (r.type == PROJECTION_RESULT_INVALID) return r;
    }
    // Input lies within overall topology bounds but no mapping covers it.
    return projection_result_gap();
}

static double entry_start(ProjectionEntry e) {
    return e.is_interval ? e.interval.start.v : e.ordinate.v;
}

static double entry_end(ProjectionEntry e) {
    return e.is_interval ? e.interval.end.v : e.ordinate.v;
}

static int compare_entries_by_start(const void* a, const void* b) {
    const ProjectionEntry* ea = (const ProjectionEntry*)a;
    const ProjectionEntry* eb = (const ProjectionEntry*)b;
    double sa = entry_start(*ea);
    double sb = entry_start(*eb);
    if (sa < sb) return -1;
    if (sa > sb) return 1;
    double ta = entry_end(*ea);
    double tb = entry_end(*eb);
    if (ta < tb) return -1;
    if (ta > tb) return 1;
    return 0;
}

static ProjectionEntry make_point_entry(double x) {
    ProjectionEntry e;
    e.is_interval = false;
    e.ordinate = ordinate_init(x);
    e.interval.start = ordinate_init(x);
    e.interval.end = ordinate_init(x);
    return e;
}

static ProjectionEntry make_interval_entry(double start, double end) {
    ProjectionEntry e;
    if (start > end) {
        double tmp = start;
        start = end;
        end = tmp;
    }
    if (values_nearly_equal(start, end)) return make_point_entry((start + end) * 0.5);
    e.is_interval = true;
    e.ordinate = ordinate_init(start);
    e.interval.start = ordinate_init(start);
    e.interval.end = ordinate_init(end);
    return e;
}

WrStatus topology_project_inverse(const Topology* self,
                                  Ordinate output,
                                  ProjectionEntryList* out,
                                  WrAllocator alloc) {
    if (!self || !out || !allocator_valid(alloc) || isnan(output.v)) {
        return WR_STATUS_INVALID_ARGUMENT;
    }
    if (self->count == 0) return WR_STATUS_OUT_OF_BOUNDS;

    ContinuousInterval ob;
    if (!topology_output_bounds(self, &ob)) return WR_STATUS_OUT_OF_BOUNDS;
    if (!point_in_closed_with_tolerance(output, ob)) {
        return WR_STATUS_OUT_OF_BOUNDS;
    }

    ProjectionEntryList raw;
    projection_entry_list_init(&raw);

    for (size_t i = 0; i < self->count; ++i) {
        const Mapping* m = self->mappings[i];
        if (!m) continue;
        if (mapping_kind(m) == WR_MAPPING_EMPTY) continue;
        ProjectionResult r = mapping_project_inverse(m, output);
        if (r.type == PROJECTION_RESULT_SUCCESS_ORDINATE) {
            if (!entry_list_push(&raw, make_point_entry(r.data.ordinate.v), alloc)) {
                projection_entry_list_free(&raw, alloc);
                return WR_STATUS_NO_MEMORY;
            }
        } else if (r.type == PROJECTION_RESULT_SUCCESS_INTERVAL) {
            if (!entry_list_push(&raw,
                                 make_interval_entry(r.data.interval.start.v,
                                                     r.data.interval.end.v),
                                 alloc)) {
                projection_entry_list_free(&raw, alloc);
                return WR_STATUS_NO_MEMORY;
            }
        } else if (r.type == PROJECTION_RESULT_INVALID) {
            projection_entry_list_free(&raw, alloc);
            return WR_STATUS_INVALID_MAPPING;
        }
    }

    if (raw.count == 0) {
        projection_entry_list_free(&raw, alloc);
        return WR_STATUS_GAP;
    }

    if (raw.count > 1) {
        qsort(raw.entries, raw.count, sizeof(ProjectionEntry), compare_entries_by_start);
    }

    // Merge overlapping/touching entries into a normalized sorted result.
    for (size_t i = 0; i < raw.count; ++i) {
        ProjectionEntry cur = raw.entries[i];
        double cs = entry_start(cur);
        double ce = entry_end(cur);
        if (ce < cs) {
            double tmp = cs;
            cs = ce;
            ce = tmp;
        }
        if (out->count == 0) {
            if (!entry_list_push(out, make_interval_entry(cs, ce), alloc)) {
                projection_entry_list_free(&raw, alloc);
                projection_entry_list_free(out, alloc);
                return WR_STATUS_NO_MEMORY;
            }
            continue;
        }
        ProjectionEntry* prev = &out->entries[out->count - 1];
        double ps = entry_start(*prev);
        double pe = entry_end(*prev);
        double scale = fmax(1.0, fmax(fabs(pe), fabs(cs)));
        double eps = 1e-12 * scale;
        if (cs <= pe + eps) {
            if (ce > pe) {
                *prev = make_interval_entry(ps, ce);
            }
        } else {
            if (!entry_list_push(out, make_interval_entry(cs, ce), alloc)) {
                projection_entry_list_free(&raw, alloc);
                projection_entry_list_free(out, alloc);
                return WR_STATUS_NO_MEMORY;
            }
        }
    }

    projection_entry_list_free(&raw, alloc);
    if (out->count == 0) return WR_STATUS_GAP;
    return WR_STATUS_OK;
}

static int compare_mapping_ptr_by_input_start(const void* a, const void* b) {
    const Mapping* ma = *(const Mapping* const*)a;
    const Mapping* mb = *(const Mapping* const*)b;
    ContinuousInterval ia = { ordinate_init(0.0), ordinate_init(0.0) };
    ContinuousInterval ib = { ordinate_init(0.0), ordinate_init(0.0) };
    mapping_input_bounds(ma, &ia);
    mapping_input_bounds(mb, &ib);
    if (ia.start.v < ib.start.v) return -1;
    if (ia.start.v > ib.start.v) return 1;
    if (ia.end.v < ib.end.v) return -1;
    if (ia.end.v > ib.end.v) return 1;
    return 0;
}

Topology* topology_join(const Topology* a2b,
                        const Topology* b2c,
                        WrAllocator alloc,
                        WrStatus* status) {
    if (status) *status = WR_STATUS_OK;
    if (!a2b || !b2c || !allocator_valid(alloc)) {
        if (status) *status = WR_STATUS_INVALID_ARGUMENT;
        return NULL;
    }
    if (a2b->count == 0 || b2c->count == 0) {
        return topology_empty_create(alloc);
    }

    ContinuousInterval a_out, b_in;
    if (!topology_output_bounds(a2b, &a_out) ||
        !topology_input_bounds(b2c, &b_in)) {
        return topology_empty_create(alloc);
    }

    ContinuousInterval b_range;
    if (!interval_intersection_closed(a_out, b_in, &b_range)) {
        return topology_empty_create(alloc);
    }

    Topology* result = topology_alloc_empty(alloc);
    if (!result) {
        if (status) *status = WR_STATUS_NO_MEMORY;
        return NULL;
    }

    for (size_t i = 0; i < a2b->count; ++i) {
        const Mapping* ma = a2b->mappings[i];
        if (!ma || mapping_kind(ma) == WR_MAPPING_EMPTY) continue;
        ContinuousInterval ma_out;
        if (!mapping_output_bounds(ma, &ma_out)) continue;

        for (size_t j = 0; j < b2c->count; ++j) {
            const Mapping* mb = b2c->mappings[j];
            if (!mb || mapping_kind(mb) == WR_MAPPING_EMPTY) continue;
            ContinuousInterval mb_in;
            if (!mapping_input_bounds(mb, &mb_in)) continue;

            ContinuousInterval dummy;
            if (!interval_intersection_closed(ma_out, mb_in, &dummy)) continue;

            WrStatus local_status = WR_STATUS_OK;
            Mapping* joined = mapping_join(ma, mb, alloc, &local_status);
            if (!joined) {
                topology_destroy(result, alloc);
                if (status) *status = local_status == WR_STATUS_OK
                    ? WR_STATUS_INVALID_MAPPING : local_status;
                return NULL;
            }
            if (local_status != WR_STATUS_OK) {
                mapping_destroy(joined, alloc);
                topology_destroy(result, alloc);
                if (status) *status = local_status;
                return NULL;
            }
            if (mapping_kind(joined) == WR_MAPPING_EMPTY) {
                mapping_destroy(joined, alloc);
                continue;
            }
            if (!topology_push_mapping(result, joined, alloc)) {
                mapping_destroy(joined, alloc);
                topology_destroy(result, alloc);
                if (status) *status = WR_STATUS_NO_MEMORY;
                return NULL;
            }
        }
    }

    if (result->count > 1) {
        qsort(result->mappings, result->count, sizeof(Mapping*),
              compare_mapping_ptr_by_input_start);
    }
    if (status) *status = WR_STATUS_OK;
    return result;
}
