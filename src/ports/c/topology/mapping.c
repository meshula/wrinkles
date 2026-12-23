// mapping.c - C17 implementation of Wrinkles Mapping primitives

#include "mapping.h"
#include "../curve/linear_curve.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static void* wr_default_alloc(void* ctx, size_t size) {
    (void)ctx;
    return malloc(size ? size : 1);
}

static void wr_default_free(void* ctx, void* ptr) {
    (void)ctx;
    free(ptr);
}

WrAllocator wr_allocator_default(void) {
    WrAllocator a;
    a.ctx = NULL;
    a.alloc = wr_default_alloc;
    a.free = wr_default_free;
    return a;
}

struct Mapping {
    WrMappingKind kind;
    union {
        ContinuousInterval empty_range;
        struct {
            ContinuousInterval input_bounds;
            AffineTransform1D xform;
        } affine;
        struct {
            ControlPoint* knots;
            size_t count;
        } linear;
    } as;
};

static bool allocator_valid(WrAllocator alloc) {
    return alloc.alloc != NULL && alloc.free != NULL;
}

static bool interval_bounds_valid(ContinuousInterval i) {
    if (isnan(i.start.v) || isnan(i.end.v)) return false;
    return i.start.v <= i.end.v;
}

static bool ordinate_in_closed(Ordinate x, ContinuousInterval i) {
    if (isnan(x.v)) return false;
    return x.v >= i.start.v && x.v <= i.end.v;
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

static bool mapping_linear_is_monotonic(const ControlPoint* knots, size_t n) {
    if (n <= 1) return true;
    bool rising = false;
    bool falling = false;
    for (size_t i = 0; i + 1 < n; ++i) {
        if (!(knots[i].in.v < knots[i + 1].in.v)) return false;
        double d = knots[i + 1].out.v - knots[i].out.v;
        if (d > 0.0) rising = true;
        else if (d < 0.0) falling = true;
        if (rising && falling) return false;
    }
    return true;
}

//-----------------------------------------------------------------------------
// Constructors / lifecycle
//-----------------------------------------------------------------------------

Mapping* mapping_empty_create(WrAllocator alloc, ContinuousInterval defined_range) {
    if (!allocator_valid(alloc)) return NULL;
    if (!interval_bounds_valid(defined_range)) return NULL;
    Mapping* m = (Mapping*)wr_allocator_alloc(alloc, sizeof(Mapping));
    if (!m) return NULL;
    m->kind = WR_MAPPING_EMPTY;
    m->as.empty_range = defined_range;
    return m;
}

Mapping* mapping_affine_create(WrAllocator alloc,
                               ContinuousInterval input_bounds,
                               AffineTransform1D xform) {
    if (!allocator_valid(alloc)) return NULL;
    if (!interval_bounds_valid(input_bounds)) return NULL;
    if (isnan(xform.offset.v) || isnan(xform.scale.v)) return NULL;
    Mapping* m = (Mapping*)wr_allocator_alloc(alloc, sizeof(Mapping));
    if (!m) return NULL;
    m->kind = WR_MAPPING_AFFINE;
    m->as.affine.input_bounds = input_bounds;
    m->as.affine.xform = xform;
    return m;
}

Mapping* mapping_linear_create(WrAllocator alloc,
                               const ControlPoint* knots,
                               size_t knot_count) {
    if (!allocator_valid(alloc) || knots == NULL || knot_count == 0) return NULL;
    for (size_t i = 0; i < knot_count; ++i) {
        if (!isfinite(knots[i].in.v) || !isfinite(knots[i].out.v)) return NULL;
    }
    if (!mapping_linear_is_monotonic(knots, knot_count)) return NULL;

    Mapping* m = (Mapping*)wr_allocator_alloc(alloc, sizeof(Mapping));
    if (!m) return NULL;
    ControlPoint* copy = (ControlPoint*)wr_allocator_alloc(
        alloc, sizeof(ControlPoint) * knot_count);
    if (!copy) {
        wr_allocator_free(alloc, m);
        return NULL;
    }
    memcpy(copy, knots, sizeof(ControlPoint) * knot_count);
    m->kind = WR_MAPPING_LINEAR;
    m->as.linear.knots = copy;
    m->as.linear.count = knot_count;
    return m;
}

Mapping* mapping_clone(const Mapping* self, WrAllocator alloc) {
    if (!self) return NULL;
    switch (self->kind) {
        case WR_MAPPING_EMPTY:
            return mapping_empty_create(alloc, self->as.empty_range);
        case WR_MAPPING_AFFINE:
            return mapping_affine_create(alloc,
                                         self->as.affine.input_bounds,
                                         self->as.affine.xform);
        case WR_MAPPING_LINEAR:
            return mapping_linear_create(alloc,
                                         self->as.linear.knots,
                                         self->as.linear.count);
        default:
            return NULL;
    }
}

void mapping_destroy(Mapping* self, WrAllocator alloc) {
    if (!self) return;
    if (self->kind == WR_MAPPING_LINEAR) {
        wr_allocator_free(alloc, self->as.linear.knots);
    }
    wr_allocator_free(alloc, self);
}

//-----------------------------------------------------------------------------
// Inspection
//-----------------------------------------------------------------------------

WrMappingKind mapping_kind(const Mapping* self) {
    if (!self) return WR_MAPPING_EMPTY;
    return self->kind;
}

bool mapping_input_bounds(const Mapping* self, ContinuousInterval* out_bounds) {
    if (!self || !out_bounds) return false;
    switch (self->kind) {
        case WR_MAPPING_EMPTY:
            *out_bounds = self->as.empty_range;
            return true;
        case WR_MAPPING_AFFINE:
            *out_bounds = self->as.affine.input_bounds;
            return true;
        case WR_MAPPING_LINEAR:
            if (self->as.linear.count == 0) return false;
            out_bounds->start = self->as.linear.knots[0].in;
            out_bounds->end = self->as.linear.knots[self->as.linear.count - 1].in;
            return true;
        default:
            return false;
    }
}

bool mapping_output_bounds(const Mapping* self, ContinuousInterval* out_bounds) {
    if (!self || !out_bounds) return false;
    switch (self->kind) {
        case WR_MAPPING_EMPTY:
            *out_bounds = self->as.empty_range;
            return true;
        case WR_MAPPING_AFFINE: {
            ContinuousInterval transformed = affine_transform_1d_applied_to_bounds(
                self->as.affine.xform, self->as.affine.input_bounds);
            out_bounds->start = ordinate_min(transformed.start, transformed.end);
            out_bounds->end = ordinate_max(transformed.start, transformed.end);
            return true;
        }
        case WR_MAPPING_LINEAR: {
            if (self->as.linear.count == 0) return false;
            double lo = self->as.linear.knots[0].out.v;
            double hi = lo;
            for (size_t i = 1; i < self->as.linear.count; ++i) {
                double v = self->as.linear.knots[i].out.v;
                if (v < lo) lo = v;
                if (v > hi) hi = v;
            }
            out_bounds->start = ordinate_init(lo);
            out_bounds->end = ordinate_init(hi);
            return true;
        }
        default:
            return false;
    }
}

//-----------------------------------------------------------------------------
// Forward projection
//-----------------------------------------------------------------------------

static ProjectionResult project_linear_forward(const Mapping* self, Ordinate input) {
    const ControlPoint* knots = self->as.linear.knots;
    size_t n = self->as.linear.count;
    if (n == 0) return projection_result_invalid();
    if (!ordinate_in_closed(input, (ContinuousInterval){ knots[0].in, knots[n - 1].in })) {
        return projection_result_out_of_bounds();
    }
    if (n == 1) {
        return ordinate_eql(input, knots[0].in)
            ? projection_result_success_ordinate(knots[0].out)
            : projection_result_out_of_bounds();
    }
    for (size_t i = 0; i + 1 < n; ++i) {
        const ControlPoint* a = &knots[i];
        const ControlPoint* b = &knots[i + 1];
        if (input.v >= a->in.v && input.v <= b->in.v) {
            if (ordinate_eql(a->in, b->in)) {
                return projection_result_success_ordinate(a->out);
            }
            double u = (input.v - a->in.v) / (b->in.v - a->in.v);
            double out = a->out.v + u * (b->out.v - a->out.v);
            return projection_result_success_ordinate(ordinate_init(out));
        }
    }
    return projection_result_out_of_bounds();
}

ProjectionResult mapping_project(const Mapping* self, Ordinate input) {
    if (!self || isnan(input.v)) return projection_result_invalid();
    switch (self->kind) {
        case WR_MAPPING_EMPTY:
            if (point_in_closed_with_tolerance(input, self->as.empty_range)) {
                return projection_result_gap();
            }
            return projection_result_out_of_bounds();
        case WR_MAPPING_AFFINE: {
            if (!point_in_closed_with_tolerance(input, self->as.affine.input_bounds)) {
                return projection_result_out_of_bounds();
            }
            Ordinate out = affine_transform_1d_applied_to_ordinate(
                self->as.affine.xform, input);
            return projection_result_success_ordinate(out);
        }
        case WR_MAPPING_LINEAR:
            return project_linear_forward(self, input);
        default:
            return projection_result_invalid();
    }
}

//-----------------------------------------------------------------------------
// Inverse projection
//-----------------------------------------------------------------------------

static ProjectionResult project_affine_inverse(const Mapping* self, Ordinate output) {
    const ContinuousInterval input_bounds = self->as.affine.input_bounds;
    const AffineTransform1D xform = self->as.affine.xform;

    ContinuousInterval output_bounds;
    if (!mapping_output_bounds(self, &output_bounds)) return projection_result_invalid();
    if (!point_in_closed_with_tolerance(output, output_bounds)) {
        return projection_result_out_of_bounds();
    }

    if (xform.scale.v == 0.0) {
        if (values_nearly_equal(output.v, xform.offset.v)) {
            if (ordinate_eql(input_bounds.start, input_bounds.end)) {
                return projection_result_success_ordinate(input_bounds.start);
            }
            return projection_result_success_interval(input_bounds);
        }
        return projection_result_out_of_bounds();
    }

    AffineTransform1D inv = affine_transform_1d_inverted(xform);
    Ordinate input = affine_transform_1d_applied_to_ordinate(inv, output);
    if (!point_in_closed_with_tolerance(input, input_bounds)) {
        return projection_result_out_of_bounds();
    }
    return projection_result_success_ordinate(input);
}

static ProjectionResult project_linear_inverse(const Mapping* self, Ordinate output) {
    const ControlPoint* knots = self->as.linear.knots;
    size_t n = self->as.linear.count;
    if (n == 0) return projection_result_invalid();

    ContinuousInterval out_bounds;
    if (!mapping_output_bounds(self, &out_bounds)) return projection_result_invalid();
    if (!point_in_closed_with_tolerance(output, out_bounds)) {
        return projection_result_out_of_bounds();
    }
    if (n == 1) {
        return values_nearly_equal(output.v, knots[0].out.v)
            ? projection_result_success_ordinate(knots[0].in)
            : projection_result_out_of_bounds();
    }

    bool found = false;
    double xmin = 0.0;
    double xmax = 0.0;
    for (size_t i = 0; i + 1 < n; ++i) {
        const ControlPoint* a = &knots[i];
        const ControlPoint* b = &knots[i + 1];
        double oa = a->out.v;
        double ob = b->out.v;
        double xa = a->in.v;
        double xb = b->in.v;

        double lo = oa <= ob ? oa : ob;
        double hi = oa >= ob ? oa : ob;
        double tol = 1e-12 * fmax(1.0, fmax(fabs(lo), fabs(hi)));

        if (oa == ob) {
            if (fabs(output.v - oa) <= tol) {
                double left = xa <= xb ? xa : xb;
                double right = xa >= xb ? xa : xb;
                if (!found) {
                    found = true;
                    xmin = left;
                    xmax = right;
                } else {
                    if (left < xmin) xmin = left;
                    if (right > xmax) xmax = right;
                }
            }
            continue;
        }

        if (output.v < lo - tol || output.v > hi + tol) continue;
        double u = (output.v - oa) / (ob - oa);
        if (u < 0.0 && u > -1e-12) u = 0.0;
        if (u > 1.0 && u < 1.0 + 1e-12) u = 1.0;
        if (u < 0.0 || u > 1.0) continue;
        double x = xa + u * (xb - xa);
        if (!found) {
            found = true;
            xmin = x;
            xmax = x;
        } else {
            if (x < xmin) xmin = x;
            if (x > xmax) xmax = x;
        }
    }

    if (!found) return projection_result_out_of_bounds();
    if (values_nearly_equal(xmin, xmax)) {
        return projection_result_success_ordinate(ordinate_init((xmin + xmax) * 0.5));
    }
    return projection_result_success_interval((ContinuousInterval){
        ordinate_init(xmin), ordinate_init(xmax)
    });
}

ProjectionResult mapping_project_inverse(const Mapping* self, Ordinate output) {
    if (!self || isnan(output.v)) return projection_result_invalid();
    switch (self->kind) {
        case WR_MAPPING_EMPTY:
            if (point_in_closed_with_tolerance(output, self->as.empty_range)) {
                return projection_result_gap();
            }
            return projection_result_out_of_bounds();
        case WR_MAPPING_AFFINE:
            return project_affine_inverse(self, output);
        case WR_MAPPING_LINEAR:
            return project_linear_inverse(self, output);
        default:
            return projection_result_invalid();
    }
}

//-----------------------------------------------------------------------------
// Join / composition
//-----------------------------------------------------------------------------

static Mapping* make_empty_like(const Mapping* a2b,
                                WrAllocator alloc,
                                WrStatus* status) {
    ContinuousInterval bounds = { ordinate_init(0.0), ordinate_init(0.0) };
    mapping_input_bounds(a2b, &bounds);
    Mapping* result = mapping_empty_create(alloc, bounds);
    if (!result) {
        if (status) *status = WR_STATUS_NO_MEMORY;
        return NULL;
    }
    if (status) *status = WR_STATUS_OK;
    return result;
}

typedef struct Pair {
    double x;
    double y;
} Pair;

typedef struct OrdinateVec {
    Ordinate* items;
    size_t count;
    size_t capacity;
} OrdinateVec;

static bool vec_push(OrdinateVec* v, Ordinate x, WrAllocator alloc) {
    if (v->count == v->capacity) {
        size_t new_cap = v->capacity ? v->capacity * 2 : 8;
        Ordinate* new_items = (Ordinate*)wr_allocator_alloc(
            alloc, new_cap * sizeof(Ordinate));
        if (!new_items) return false;
        for (size_t i = 0; i < v->count; ++i) new_items[i] = v->items[i];
        if (v->items) wr_allocator_free(alloc, v->items);
        v->items = new_items;
        v->capacity = new_cap;
    }
    v->items[v->count++] = x;
    return true;
}

static void collect_preimages(const Mapping* m,
                              Ordinate target,
                              OrdinateVec* xs,
                              WrAllocator alloc,
                              bool* ok) {
    if (!*ok) return;
    ProjectionResult r = mapping_project_inverse(m, target);
    if (r.type == PROJECTION_RESULT_SUCCESS_ORDINATE) {
        *ok = vec_push(xs, r.data.ordinate, alloc);
    } else if (r.type == PROJECTION_RESULT_SUCCESS_INTERVAL) {
        *ok = vec_push(xs, r.data.interval.start, alloc) &&
              vec_push(xs, r.data.interval.end, alloc);
    }
}

static int compare_pairs_by_x(const void* a, const void* b) {
    const Pair* pa = (const Pair*)a;
    const Pair* pb = (const Pair*)b;
    if (pa->x < pb->x) return -1;
    if (pa->x > pb->x) return 1;
    return 0;
}

static Mapping* mapping_join_linear_composition(const Mapping* a2b,
                                                 const Mapping* b2c,
                                                 ContinuousInterval b_range,
                                                 WrAllocator alloc,
                                                 WrStatus* status) {
    OrdinateVec xs = { NULL, 0, 0 };
    bool ok = true;

    ContinuousInterval a_in;
    if (!mapping_input_bounds(a2b, &a_in)) {
        if (status) *status = WR_STATUS_INVALID_MAPPING;
        return NULL;
    }
    ok = ok && vec_push(&xs, a_in.start, alloc) && vec_push(&xs, a_in.end, alloc);

    if (a2b->kind == WR_MAPPING_LINEAR) {
        for (size_t i = 0; i < a2b->as.linear.count && ok; ++i) {
            ok = vec_push(&xs, a2b->as.linear.knots[i].in, alloc);
        }
    }
    if (b2c->kind == WR_MAPPING_LINEAR) {
        for (size_t i = 0; i < b2c->as.linear.count && ok; ++i) {
            collect_preimages(a2b, b2c->as.linear.knots[i].in, &xs, alloc, &ok);
        }
    }
    collect_preimages(a2b, b_range.start, &xs, alloc, &ok);
    collect_preimages(a2b, b_range.end, &xs, alloc, &ok);

    if (!ok) {
        if (xs.items) wr_allocator_free(alloc, xs.items);
        if (status) *status = WR_STATUS_NO_MEMORY;
        return NULL;
    }

    Pair* pairs = NULL;
    size_t pair_count = 0;
    size_t pair_cap = 0;
    for (size_t i = 0; i < xs.count; ++i) {
        ProjectionResult ra = mapping_project(a2b, xs.items[i]);
        if (ra.type != PROJECTION_RESULT_SUCCESS_ORDINATE) continue;
        Ordinate mid = ra.data.ordinate;
        if (!point_in_closed_with_tolerance(mid, b_range)) continue;
        ProjectionResult rb = mapping_project(b2c, mid);
        if (rb.type != PROJECTION_RESULT_SUCCESS_ORDINATE) continue;
        if (pair_count == pair_cap) {
            size_t new_cap = pair_cap ? pair_cap * 2 : 8;
            Pair* np = (Pair*)wr_allocator_alloc(alloc, new_cap * sizeof(Pair));
            if (!np) {
                if (pairs) wr_allocator_free(alloc, pairs);
                if (xs.items) wr_allocator_free(alloc, xs.items);
                if (status) *status = WR_STATUS_NO_MEMORY;
                return NULL;
            }
            for (size_t j = 0; j < pair_count; ++j) np[j] = pairs[j];
            if (pairs) wr_allocator_free(alloc, pairs);
            pairs = np;
            pair_cap = new_cap;
        }
        pairs[pair_count++] = (Pair){ xs.items[i].v, rb.data.ordinate.v };
    }
    if (xs.items) wr_allocator_free(alloc, xs.items);

    if (pair_count == 0) {
        if (pairs) wr_allocator_free(alloc, pairs);
        return make_empty_like(a2b, alloc, status);
    }

    qsort(pairs, pair_count, sizeof(Pair), compare_pairs_by_x);

    // Deduplicate adjacent equal/near-equal x values.
    size_t unique_count = 0;
    for (size_t i = 0; i < pair_count; ++i) {
        if (unique_count > 0 &&
            values_nearly_equal(pairs[unique_count - 1].x, pairs[i].x)) {
            // Keep the existing sample; y should agree to rounding.
            continue;
        }
        pairs[unique_count++] = pairs[i];
    }

    ControlPoint* knots = (ControlPoint*)wr_allocator_alloc(
        alloc, unique_count * sizeof(ControlPoint));
    if (!knots) {
        if (pairs) wr_allocator_free(alloc, pairs);
        if (status) *status = WR_STATUS_NO_MEMORY;
        return NULL;
    }
    for (size_t i = 0; i < unique_count; ++i) {
        knots[i] = control_point_init(pairs[i].x, pairs[i].y);
    }

    Mapping* result = mapping_linear_create(alloc, knots, unique_count);
    wr_allocator_free(alloc, knots);
    if (pairs) wr_allocator_free(alloc, pairs);
    if (!result) {
        if (status) *status = WR_STATUS_INVALID_MAPPING;
        return NULL;
    }
    if (status) *status = WR_STATUS_OK;
    return result;
}

Mapping* mapping_join(const Mapping* a2b,
                      const Mapping* b2c,
                      WrAllocator alloc,
                      WrStatus* status) {
    if (status) *status = WR_STATUS_OK;
    if (!a2b || !b2c || !allocator_valid(alloc)) {
        if (status) *status = WR_STATUS_INVALID_ARGUMENT;
        return NULL;
    }

    if (a2b->kind == WR_MAPPING_EMPTY || b2c->kind == WR_MAPPING_EMPTY) {
        return make_empty_like(a2b, alloc, status);
    }

    ContinuousInterval a_out, b_in;
    if (!mapping_output_bounds(a2b, &a_out) ||
        !mapping_input_bounds(b2c, &b_in)) {
        if (status) *status = WR_STATUS_INVALID_MAPPING;
        return NULL;
    }

    ContinuousInterval b_range;
    if (!interval_intersection_closed(a_out, b_in, &b_range)) {
        return make_empty_like(a2b, alloc, status);
    }

    if (a2b->kind == WR_MAPPING_AFFINE && b2c->kind == WR_MAPPING_AFFINE) {
        ContinuousInterval a_in = a2b->as.affine.input_bounds;
        ContinuousInterval composed_in = a_in;

        if (a2b->as.affine.xform.scale.v == 0.0) {
            if (!point_in_closed_with_tolerance(a2b->as.affine.xform.offset, b_range)) {
                return make_empty_like(a2b, alloc, status);
            }
        } else {
            AffineTransform1D inv = affine_transform_1d_inverted(a2b->as.affine.xform);
            ContinuousInterval inverse_b = affine_transform_1d_applied_to_bounds(inv, b_range);
            ContinuousInterval sorted_inverse_b;
            sorted_inverse_b.start = ordinate_min(inverse_b.start, inverse_b.end);
            sorted_inverse_b.end = ordinate_max(inverse_b.start, inverse_b.end);
            if (!interval_intersection_closed(a_in, sorted_inverse_b, &composed_in)) {
                return make_empty_like(a2b, alloc, status);
            }
        }

        AffineTransform1D xform = affine_transform_1d_applied_to_transform(
            b2c->as.affine.xform, a2b->as.affine.xform);
        Mapping* result = mapping_affine_create(alloc, composed_in, xform);
        if (!result) {
            if (status) *status = WR_STATUS_NO_MEMORY;
            return NULL;
        }
        if (status) *status = WR_STATUS_OK;
        return result;
    }

    return mapping_join_linear_composition(a2b, b2c, b_range, alloc, status);
}
