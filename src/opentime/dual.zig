//! Automatic differentiation with dual numbers library based on the comath
//! module.
//!
//! Math on duals automatically computes derivatives, stored in the `.i`
//! component.
//!
//! IE, given a dual d1 and d2, (d1 + d2) * d2 => d3 will compute the real
//! value of (d1.real + d1.real) * d2.real and simultanesouly compute and store
//! the deriviative in the d3.i (imaginary) component.
//!
//! These are built out to support use in comath for polymorphic math.

const std = @import("std");

const ordinate = @import("ordinate.zig");
const comath_wrapper = @import("comath_wrapper.zig");

/// Build a dual type around type `inner_type`, resolving to
/// `DualOfNumberType`
/// or `DualOfStruct` as necessary.
pub fn DualOf(
    comptime inner_type: type,
) type
{
    return switch (@typeInfo(inner_type)) {
        .@"struct" => DualOfStruct(inner_type),
        else => DualOfNumberType(inner_type),
    };
}

test "Dual: float + float"
{
    const result = comath_wrapper.eval("x + 3", .{ .x = 1 });
    try std.testing.expectEqual(4, result);
}

test "Dual: dual + float"
{
    const result = comath_wrapper.eval(
        "x + three",
        .{
            .x = Dual_Ord{
                .r = ordinate.Ordinate.init(3),
                .i = ordinate.Ordinate.one,
            },
            .three = Dual_Ord.init(3),
        },
    );

    try ordinate.expect_ordinate_equal(ordinate.Ordinate.init(6), result.r);
}

test "Dual: * float"
{
    const result = comath_wrapper.eval(
        "x * 3",
        .{
            .x = Dual_Ord{
                .r = ordinate.Ordinate.init(3),
                .i = ordinate.Ordinate.init(1),
            },
        },
    );
    try std.testing.expectEqual(ordinate.Ordinate.init(9), result.r);
}

/// Dual with `opentime.Ordinate` as the inner type.
pub const Dual_Ord = DualOf(ordinate.Ordinate);

/// Dual type wrapper around a POD number type.
pub fn DualOfNumberType(
    comptime inner_type: type,
) type
{
    return struct {
        /// Real component.
        r: inner_type,
        /// Infinitesimal component.
        i: inner_type,

        /// The inner type of the Dual.
        pub const InnerType = inner_type;

        /// Sentinel field detectable at comptime to determine if the Struct
        /// is
        /// a dual type.
        pub const __IS_DUAL = true;

        /// Initialize with i = 0.
        pub fn init(
            /// Real component of the resulting dual.
            r: inner_type,
        ) @This()
        {
            return .{ .r = r, .i = 0 };
        }

        /// Negate both the real and dual components.
        pub inline fn neg(
            self: @This(),
        ) @This()
        {
            return .{
                .r = -self.r,
                .i = -self.i,
            };
        }

        /// Add the real and dual components independently.
        pub inline fn add(
            self: @This(),
            rhs: anytype,
        ) @This()
        {
            return switch (is_dual_type((@TypeOf(rhs)))) {
                true => .{
                    .r = self.r + rhs.r,
                    .i = self.i + rhs.i,
                },
                else => .{
                    .r = self.r + rhs,
                    .i = self.i,
                },
            };
        }

        /// Subtract the corresponding real and dual components.
        pub inline fn sub(
            self: @This(),
            rhs: anytype,
        ) @This()
        {
            return switch (is_dual_type(@TypeOf(rhs))) {
                true => .{
                    .r = self.r - rhs.r,
                    .i = self.i - rhs.i,
                },
                else => .{
                    .r = self.r - rhs,
                    .i = self.i,
                },
            };
        }

        /// Multiply dual numbers using the product rule.
        pub inline fn mul(
            self: @This(),
            rhs: anytype,
        ) @This()
        {
            return switch (is_dual_type(@TypeOf(rhs))) {
                true => .{
                    .r = self.r * rhs.r,
                    .i = self.r * rhs.i + self.i * rhs.r,
                },
                else => .{
                    .r = self.r * rhs,
                    .i = self.i * rhs,
                },
            };
        }

        /// Compare only the real components for strict ascending order.
        pub inline fn lt(
            self: @This(),
            rhs: @This(),
        ) bool
        {
            return self.r < rhs.r;
        }

        /// Compare only the real components for strict descending order.
        pub inline fn gt(
            self: @This(),
            rhs: @This(),
        ) bool
        {
            return self.r > rhs.r;
        }

        /// Divide dual numbers using the quotient rule.
        pub inline fn div(
            self: @This(),
            rhs: anytype,
        ) @This()
        {
            return switch (is_dual_type(@TypeOf(rhs))) {
                true => .{
                    .r = self.r / rhs.r,
                    .i = (rhs.r * self.i - self.r * rhs.i) / (rhs.r * rhs.r),
                },
                else => .{
                    .r = self.r / rhs,
                    .i = (self.i) / (rhs),
                },
            };
        }

        /// derivative is self.i * f'(self.r)
        pub inline fn sqrt(
            self: @This(),
        ) @This()
        {
            return .{
                .r = std.math.sqrt(self.r),
                .i = self.i / (2 * std.math.sqrt(self.r)),
            };
        }

        /// Evaluate the cosine while propagating the dual component.
        pub inline fn cos(
            self: @This(),
        ) @This()
        {
            return .{
                .r = std.math.cos(self.r),
                .i = -self.i * std.math.sin(self.r),
            };
        }

        /// Evaluate the inverse cosine while propagating the dual component.
        pub inline fn acos(
            self: @This(),
        ) @This()
        {
            return .{
                .r = std.math.acos(self.r),
                .i = -self.i / std.math.sqrt(1 - (self.r * self.r)),
            };
        }

        /// Raise the real component to y and scale the dual component.
        pub inline fn pow(
            self: @This(),
            y: @TypeOf(self.r),
        ) @This()
        {
            return .{
                .r = std.math.pow(@TypeOf(self.r), self.r, y),
                .i = (
                    self.i
                    * (y - 1)
                    * std.math.pow(@TypeOf(self.r), self.r, y - 1)
                ),
            };
        }

        /// Write the underlying type and both components of the dual number.
        pub fn format(
            self: @This(),
            writer: *std.Io.Writer,
        ) !void
        {
            try writer.print(
                "Dual ({s}){{ {f} + {f} }}",
                .{
                    @typeName(InnerType),
                    self.r,
                    self.i,
                },
            );
        }
    };
}

/// Dual type wrapper around a struct boxed number (like `opentime.Ordinate`)
/// type.
///
/// Assumes that `inner_type` has constants .one and .zero, and implements
/// math
/// functions .add, .sub, .mul, .div, .gt, .lt, .eq, etc.
pub fn DualOfStruct(
    comptime inner_type: type,
) type
{
    return struct {
        /// real component
        r: inner_type,

        /// infinitesimal component
        i: inner_type,

        /// The inner type of the Dual.
        pub const InnerType = inner_type;

        /// This Dual type.
        pub const DualType = @This();

        /// Sentinel field detectable at comptime to determine if the Struct
        /// is
        /// a dual type.
        pub const __IS_DUAL = true;

        pub const zero_zero = DualType{
            .r = .zero,
            .i = .zero,
        };
        pub const one_zero = DualType{
            .r = .one,
            .i = .zero,
        };
        pub const epsilon = DualType{
            .r = .epsilon,
            .i = .zero,
        };

        /// Initialize with i = 0.
        pub inline fn init(
            r: anytype,
        ) @This()
        {
            return switch (@TypeOf(r)) {
                @This() => r,
                inner_type => .{
                    .r = r,
                    .i = .zero,
                },
                else => .{
                    .r = inner_type.init(r),
                    .i = .zero,
                },
            };
        }

        /// Initialize from the `InnerType.InnerType`.
        pub inline fn init_ri(
            r: anytype,
            i: anytype,
        ) @This()
        {
            return .{
                .r = switch (@TypeOf(r)) {
                    InnerType => r,
                    else => InnerType.init(r),
                },
                .i = switch (@TypeOf(i)) {
                    InnerType => i,
                    else => InnerType.init(i),
                },
            };
        }

        /// Add the operands component by component.
        pub inline fn add(
            self: @This(),
            rhs: anytype,
        ) @This()
        {
            const rhs_r = switch (is_dual_type(@TypeOf(rhs))) {
                true => rhs.r,
                else => rhs,
            };
            const rhs_i = switch (is_dual_type(@TypeOf(rhs))) {
                true => rhs.i,
                else => InnerType.init(0.0),
            };

            return .{
                .r = comath_wrapper.eval(
                    "self_r + rhs_r",
                    .{ .self_r = self.r, .rhs_r = rhs_r },
                ),
                .i = comath_wrapper.eval(
                    "self_i + rhs_i",
                    .{ .self_i = self.i, .rhs_i = rhs_i },
                ),
            };
        }

        /// Subtract the right operand from the left component by component.
        pub inline fn sub(
            self: @This(),
            rhs: anytype,
        ) @This()
        {
            const rhs_r = switch (is_dual_type(@TypeOf(rhs))) {
                true => rhs.r,
                else => rhs,
            };
            const rhs_i = switch (is_dual_type(@TypeOf(rhs))) {
                true => rhs.i,
                else => InnerType.init(0.0),
            };

            return .{
                .r = comath_wrapper.eval(
                    "self_r - rhs_r",
                    .{ .self_r = self.r, .rhs_r = rhs_r },
                ),
                .i = comath_wrapper.eval(
                    "self_i - rhs_i",
                    .{ .self_i = self.i, .rhs_i = rhs_i },
                ),
            };
        }

        /// Multiply the ordinates and propagate derivatives using the product
        /// rule.
        pub inline fn mul(
            self: @This(),
            rhs: anytype,
        ) DualType
        {
            return switch (is_dual_type(@TypeOf(rhs))) {
                true => .{
                    .r = self.r.mul(rhs.r),
                    .i = (self.r.mul(rhs.i)).add(self.i.mul(rhs.r)),
                },
                else => .{
                    .r = self.r.mul(rhs),
                    .i = self.i.mul(rhs),
                },
            };
        }

        /// Divide the ordinates and propagate derivatives using the quotient
        /// rule.
        pub inline fn div(
            self: @This(),
            rhs: anytype,
        ) @This()
        {
            return switch (is_dual_type(@TypeOf(rhs))) {
                true => .{
                    .r = self.r.div(rhs.r),
                    .i = ((rhs.r.mul(self.i)).sub(self.r.mul(rhs.i))).div(
                        rhs.r.mul(rhs.r),
                    ),
                },
                else => .{
                    .r = self.r.div(rhs),
                    .i = self.i.div(rhs),
                },
            };
        }

        /// Compute the square root and its dual component.
        pub inline fn sqrt(
            self: @This(),
        ) @This()
        {
            return .{
                .r = self.r.sqrt(),
                .i = comath_wrapper.eval(
                    "i / (sqrt_r * 2)",
                    .{
                        .i = self.i,
                        .sqrt_r = self.r.sqrt(),
                    },
                ),
            };
        }

        /// Negate both components of the dual ordinate.
        pub inline fn neg(
            self: @This(),
        ) @This()
        {
            return .{
                .r = self.r.neg(),
                .i = self.i.neg(),
            };
        }

        /// Compute the cosine and propagate its derivative.
        pub inline fn cos(
            self: @This(),
        ) @This()
        {
            return .{
                .r = (
                    InnerType.init(
                        std.math.cos(self.r.as(ordinate.Ordinate.InnerType)),
                    )
                ),
                .i = (
                    (self.i.neg()).mul(
                        InnerType.init(
                            std.math.sin(
                                self.r.as(ordinate.Ordinate.InnerType),
                            ),
                        ),
                    )
                ),
            };
        }

        /// Evaluate the inverse cosine for a dual ordinate.
        pub inline fn acos(
            self: @This(),
        ) @This()
        {
            return .{
                // XXX: Easier right now to route through f64 than build an
                //      acos out on opentime.Ordinate
                .r = InnerType.init(std.math.acos(self.r.as(InnerType))),
                .i = (
                    (self.i.neg()).div(
                        comath_wrapper.eval("- (r * r) + 1", .{ .r = self.r }),
                    ).sqrt()
                ),
            };
        }

        /// Raise the ordinate to a constant exponent and propagate its
        /// derivative.
        pub inline fn pow(
            self: @This(),
            /// exponent
            exp: anytype,
        ) @This()
        {
            return .{
                // .r = std.math.pow(@TypeOf(self.r), self.r, exp),
                .r = self.r.pow(exp),
                // .i = (
                //     self.i
                //     * (exp - 1)
                //     * std.math.pow(@TypeOf(self.r), self.r, exp - 1)
                // ),
                .i = comath_wrapper.eval(
                    "i * (exp) * pow_minus_one",
                    .{
                        .i = self.i,
                        .exp = exp,
                        .pow_minus_one = self.r.pow(exp - 1),
                    },
                ),
            };
        }

        /// Write the ordinate type and both components of the dual number.
        pub fn format(
            self: @This(),
            writer: *std.Io.Writer,
        ) !void
        {
            try writer.print(
                "Dual ({s}){{ {f} + {f} }}",
                .{
                    @typeName(InnerType),
                    self.r,
                    self.i,
                },
            );
        }

        // binary tests

        /// strict equality
        pub inline fn eql(
            self: @This(),
            rhs: anytype,
        ) bool
        {
            return switch (@TypeOf(rhs)) {
                DualType => self.r.eql(rhs.r),
                else => self.r.eql(rhs),
            };
        }

        /// approximate equality with the EPSILON as the width
        pub inline fn eql_approx(
            self: @This(),
            rhs: anytype,
        ) bool
        {
            return switch (@TypeOf(rhs)) {
                DualType => (
                    self.r.lt(epsilon.add(rhs.r))
                    and self.r.gt((epsilon.neg().add(rhs.r)))
                ),
                else => self.r.eql(rhs),
            };
        }

        /// less than rhs
        pub inline fn lt(
            self: @This(),
            rhs: anytype,
        ) bool
        {
            return switch (@TypeOf(rhs)) {
                DualType => self.r.lt(rhs.r),
                else => self.r.lt(rhs),
            };
        }

        /// less than or equal rhs
        pub inline fn lteq(
            self: @This(),
            rhs: anytype,
        ) bool
        {
            return switch (@TypeOf(rhs)) {
                DualType => self.r.lteq(rhs.r),
                else => self.r.lteq(rhs),
            };
        }

        /// greater than rhs
        pub inline fn gt(
            self: @This(),
            rhs: anytype,
        ) bool
        {
            return switch (@TypeOf(rhs)) {
                DualType => self.r.gt(rhs.r),
                else => self.r.gt(rhs),
            };
        }

        /// greater than or equal to rhs
        pub inline fn gteq(
            self: @This(),
            rhs: anytype,
        ) bool
        {
            return switch (@TypeOf(rhs)) {
                DualType => self.r.gteq(rhs.r),
                else => self.r.gteq(rhs),
            };
        }

        inline fn type_error(
            thing: anytype,
        ) void
        {
            @compileError(
                @typeName(@This())
                ++ " can only do math over floats,"
                ++ " ints, "
                ++ @typeName(InnerType)
                ++ ", and other "
                ++ @typeName(@This())
                ++ ", not: "
                ++ @typeName(@TypeOf(thing)),
            );
        }
    };
}

test "Dual: dual test polymorphic"
{
    const test_data = &.{
        // as float
        .{
            .x = 3,
            .off1 = 2,
            .off2 = 1,
            .expect = 20,
        },
        // as float dual
        .{
            .x = Dual_Ord{
                .r = ordinate.Ordinate.init(3),
                .i = ordinate.Ordinate.init(1),
            },
            .off1 = Dual_Ord.init(2),
            .off2 = Dual_Ord.init(1),
            .expect = Dual_Ord{
                .r = ordinate.Ordinate.init(20),
                .i = ordinate.Ordinate.init(9),
            },
        },
    };

    // function we want derivatives of
    const fn_str = "(x + off1) * (x + off2)";

    inline for (test_data, 0..)
        |td, i|
    {
        const value = comath_wrapper.eval(
            fn_str,
            .{ .x = td.x, .off1 = td.off1, .off2 = td.off2 },
        );

        errdefer std.debug.print(
            (
                "{d}: Failed for type: {s}, \n"
                ++ "recieved: {any}\n"
                ++ "expected: {any}\n\n"
            ),
            .{ i, @typeName(@TypeOf(td.x)), value, td.expect },
        );

        try std.testing.expect(std.meta.eql(value, td.expect));
    }
}

test "Dual: Dual_Ord sqrt (3-4-5 triangle)"
{
    const d_test = Dual_Ord{
        .r = ordinate.Ordinate.init(3 * 3 + 4 * 4),
        .i = ordinate.Ordinate.one,
    };

    try ordinate.expect_ordinate_equal(
        ordinate.Ordinate.init(5),
        d_test.sqrt().r,
    );
}

/// Check whether T is a struct declaring the dual-number marker.
pub inline fn is_dual_type(
    comptime T: type,
) bool
{
    return switch (@typeInfo(T)) {
        .@"struct" => @hasDecl(T, "__IS_DUAL"),
        else => false,
    };
}

test "Dual: binary operator test"
{
    const r1 = 8;
    const r2 = 2;

    // operations over 8 and 2
    const TestCase = struct {
        op: []const u8,
        exp_r: ordinate.Ordinate.InnerType,
        exp_i: ordinate.Ordinate.InnerType,
    };
    const tests = [_]TestCase{
        .{ .op = "add", .exp_r = 10, .exp_i = 1 },
        .{ .op = "sub", .exp_r = 6, .exp_i = 1 },
        .{ .op = "mul", .exp_r = 16, .exp_i = 2 },
        .{ .op = "div", .exp_r = 4, .exp_i = 0.5 },
    };
    inline for (tests)
        |t|
    {
        const x = Dual_Ord.init_ri(r1, 1);
        const x2 = @field(Dual_Ord, t.op)(x, Dual_Ord.init(r2));
        const x3 = @field(Dual_Ord, t.op)(x, r2);

        errdefer std.debug.print(
            "error with {s}({d}, {d}): expected [{d}, {d}], got: {f}\n",
            .{ t.op, r1, r2, t.exp_r, t.exp_i, x2 },
        );

        try ordinate.expect_ordinate_equal(
            t.exp_r,
            x2.r,
        );
        try ordinate.expect_ordinate_equal(
            t.exp_i,
            x2.i,
        );
        try ordinate.expect_ordinate_equal(
            t.exp_r,
            x3.r,
        );
        try ordinate.expect_ordinate_equal(
            t.exp_i,
            x3.i,
        );
    }
}

test "Dual: unary operator test"
{
    const r1 = 16;

    // operations over 8 and 2
    const TestCase = struct {
        op: []const u8,
        exp_r: ordinate.Ordinate.InnerType,
        exp_i: ordinate.Ordinate.InnerType,
    };
    const tests = [_]TestCase{
        .{ .op = "neg", .exp_r = -16, .exp_i = -1 },
        .{
            .op = "sqrt",
            .exp_r = 4,
            .exp_i = 1.0 / (std.math.sqrt(16.0) * 2.0),
        },
    };
    inline for (tests)
        |t|
    {
        const x = Dual_Ord.init_ri(r1, 1);
        const x2 = @field(Dual_Ord, t.op)(x);

        errdefer std.debug.print(
            "error with {s}({d}): expected [{d}, {d}], got: {f}\n",
            .{ t.op, r1, t.exp_r, t.exp_i, x2 },
        );

        try ordinate.expect_ordinate_equal(
            t.exp_r,
            x2.r,
        );
        try ordinate.expect_ordinate_equal(
            t.exp_i,
            x2.i,
        );
    }
}

test "Dual: pow"
{
    const TestCase = struct {
        x: ordinate.Ordinate.InnerType,
        exp: ordinate.Ordinate.InnerType,
        exp_r: ordinate.Ordinate.InnerType,
        exp_i: ordinate.Ordinate.InnerType,
    };
    const tests = [_]TestCase{
        .{
            .x = 4,
            .exp = 1.0 / 2.0,
            // expected
            .exp_r = 2,
            .exp_i = 1.0 / 4.0,
        },
        .{
            .x = 4,
            .exp = 3,
            // expected
            .exp_r = 64,
            .exp_i = 48,
        },
    };

    for (tests)
        |t|
    {
        const r1 = t.x;
        const r2 = t.exp;

        const x = Dual_Ord.init_ri(r1, 1);
        const x2 = x.pow(r2);

        errdefer std.debug.print(
            "error with pow({d}, {d}): expected [{d}, {d}], got: {f}\n",
            .{ r1, r2, t.exp_r, t.exp_i, x2 },
        );

        try ordinate.expect_ordinate_equal(
            t.exp_r,
            x2.r,
        );
        try ordinate.expect_ordinate_equal(
            t.exp_i,
            x2.i,
        );
    }
}
