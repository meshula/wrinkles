const std = @import("std");

const flatbuffers = @import("flatbuffers");

const @"#schema": flatbuffers.types.Schema = @import("tlb.zon");

pub const tlb = struct {
pub const @"BoundsType" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[0];

    @"Continuous" = 0,
    @"Discrete" = 1,
};

pub const @"ComposableType" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[1];

    @"Clip" = 0,
    @"Gap" = 1,
    @"Track" = 2,
    @"Stack" = 3,
    @"Warp" = 4,
    @"Transition" = 5,
    @"Timeline" = 6,
};

pub const @"DomainType" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[2];

    @"Time" = 0,
    @"Picture" = 1,
    @"Audio" = 2,
    @"Metadata" = 3,
    @"Other" = 4,
};

pub const @"MappingType" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[3];

    @"Affine" = 0,
    @"Linear" = 1,
    @"Empty" = 2,
};

pub const @"MarkerColor" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[4];

    @"Pink" = 0,
    @"Red" = 1,
    @"Orange" = 2,
    @"Yellow" = 3,
    @"Green" = 4,
    @"Cyan" = 5,
    @"Blue" = 6,
    @"Purple" = 7,
    @"Magenta" = 8,
    @"Black" = 9,
    @"White" = 10,
};

pub const @"MediaInterpolationType" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[5];

    @"Interpolate" = 0,
    @"Snap" = 1,
    @"DefaultFromDomain" = 2,
};

pub const @"MetadataType" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[6];

    @"Null" = 0,
    @"Bool" = 1,
    @"Int" = 2,
    @"Float" = 3,
    @"String" = 4,
    @"Array" = 5,
    @"KV" = 6,
};

pub const @"MissingFramePolicy" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[7];

    @"Error" = 0,
    @"Hold" = 1,
    @"Black" = 2,
};

pub const @"Signal" = enum(i8) {
    pub const @"#kind" = flatbuffers.Kind.Enum;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".enums[8];

    @"Sine" = 0,
    @"Ramp" = 1,
};

pub const @"AffineTransform1D" = struct {
    pub const @"#kind" = flatbuffers.Kind.Struct;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".structs[0];
    @"offset": f64,
    @"scale": f64,
};

pub const @"ContinuousBounds" = struct {
    pub const @"#kind" = flatbuffers.Kind.Struct;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".structs[1];
    @"start": f64,
    @"end": f64,
};

pub const @"ControlPoint" = struct {
    pub const @"#kind" = flatbuffers.Kind.Struct;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".structs[2];
    @"in_val": f64,
    @"out_val": f64,
};

pub const @"DiscreteBounds" = struct {
    pub const @"#kind" = flatbuffers.Kind.Struct;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".structs[3];
    @"start": i64,
    @"end": i64,
};

pub const @"PackedScalar" = struct {
    pub const @"#kind" = flatbuffers.Kind.Struct;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".structs[4];
    @"bool_val": bool,
    @"int_val": i64,
    @"float_val": f64,
};

pub const @"MediaDataReference" = union(enum(u8)) {
    pub const @"#kind" = flatbuffers.Kind.Union;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".unions[0];

    NONE: void = 0,
    @"URIReference": @"tlb".@"URIReference" = 1,
    @"SignalReference": @"tlb".@"SignalReference" = 2,
    @"ImageSequenceReference": @"tlb".@"ImageSequenceReference" = 3,
    @"NullReference": @"tlb".@"NullReference" = 4,
};

pub const @"RateSpecifier" = union(enum(u8)) {
    pub const @"#kind" = flatbuffers.Kind.Union;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".unions[1];

    NONE: void = 0,
    @"IntRate": @"tlb".@"IntRate" = 1,
    @"RationalRate": @"tlb".@"RationalRate" = 2,
};

pub const @"Bounds" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[0];
    pub const @"#constructor" = struct {
@"bounds_type": @"tlb".@"BoundsType" = @fromBackingInt(0), @"continuous": ?@"tlb".@"ContinuousBounds" = null, @"discrete": ?@"tlb".@"DiscreteBounds" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"bounds_type"(@"#self": @"Bounds") @"tlb".@"BoundsType" {
        return flatbuffers.decodeEnumField(@"tlb".@"BoundsType", 0, @"#self".@"#ref", @fromBackingInt(0));
    }

    pub fn @"continuous"(@"#self": @"Bounds") ?@"tlb".@"ContinuousBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"ContinuousBounds", 1, @"#self".@"#ref");
    }

    pub fn @"discrete"(@"#self": @"Bounds") ?@"tlb".@"DiscreteBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"DiscreteBounds", 2, @"#self".@"#ref");
    }

};

pub const @"Clip" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[1];
    pub const @"#constructor" = struct {
@"name": ?[]const u8 = null, @"bounds": ?@"tlb".@"Bounds" = null, @"media": ?@"tlb".@"MediaReference" = null, @"metadata_hash": u64 = 0, @"markers": ?[]const @"tlb".@"Marker" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"name"(@"#self": @"Clip") ?flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref");
    }

    pub fn @"bounds"(@"#self": @"Clip") ?@"tlb".@"Bounds" {
        return flatbuffers.decodeTableField(@"tlb".@"Bounds", 1, @"#self".@"#ref");
    }

    pub fn @"media"(@"#self": @"Clip") ?@"tlb".@"MediaReference" {
        return flatbuffers.decodeTableField(@"tlb".@"MediaReference", 2, @"#self".@"#ref");
    }

    pub fn @"metadata_hash"(@"#self": @"Clip") u64 {
        return flatbuffers.decodeScalarField(u64, 3, @"#self".@"#ref", 0);
    }

    pub fn @"markers"(@"#self": @"Clip") ?flatbuffers.Vector(@"tlb".@"Marker") {
        return flatbuffers.decodeVectorField(@"tlb".@"Marker", 4, @"#self".@"#ref");
    }

};

pub const @"Collection" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[2];
    pub const @"#constructor" = struct {
@"schema_version": u32 = 2, @"name": ?[]const u8 = null, @"description": ?[]const u8 = null, @"children": ?[]const @"tlb".@"ComposableWrapper" = null, @"metadata_map": ?@"tlb".@"MetadataMap" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"schema_version"(@"#self": @"Collection") u32 {
        return flatbuffers.decodeScalarField(u32, 0, @"#self".@"#ref", 2);
    }

    pub fn @"name"(@"#self": @"Collection") ?flatbuffers.String {
        return flatbuffers.decodeStringField(1, @"#self".@"#ref");
    }

    pub fn @"description"(@"#self": @"Collection") ?flatbuffers.String {
        return flatbuffers.decodeStringField(2, @"#self".@"#ref");
    }

    pub fn @"children"(@"#self": @"Collection") ?flatbuffers.Vector(@"tlb".@"ComposableWrapper") {
        return flatbuffers.decodeVectorField(@"tlb".@"ComposableWrapper", 3, @"#self".@"#ref");
    }

    pub fn @"metadata_map"(@"#self": @"Collection") ?@"tlb".@"MetadataMap" {
        return flatbuffers.decodeTableField(@"tlb".@"MetadataMap", 4, @"#self".@"#ref");
    }

};

pub const @"ComposableWrapper" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[3];
    pub const @"#constructor" = struct {
@"comp_type": @"tlb".@"ComposableType" = @fromBackingInt(0), @"clip": ?@"tlb".@"Clip" = null, @"gap": ?@"tlb".@"Gap" = null, @"track": ?@"tlb".@"Track" = null, @"stack": ?@"tlb".@"Stack" = null, @"warp": ?@"tlb".@"Warp" = null, @"transition": ?@"tlb".@"Transition" = null, @"timeline": ?@"tlb".@"Timeline" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"comp_type"(@"#self": @"ComposableWrapper") @"tlb".@"ComposableType" {
        return flatbuffers.decodeEnumField(@"tlb".@"ComposableType", 0, @"#self".@"#ref", @fromBackingInt(0));
    }

    pub fn @"clip"(@"#self": @"ComposableWrapper") ?@"tlb".@"Clip" {
        return flatbuffers.decodeTableField(@"tlb".@"Clip", 1, @"#self".@"#ref");
    }

    pub fn @"gap"(@"#self": @"ComposableWrapper") ?@"tlb".@"Gap" {
        return flatbuffers.decodeTableField(@"tlb".@"Gap", 2, @"#self".@"#ref");
    }

    pub fn @"track"(@"#self": @"ComposableWrapper") ?@"tlb".@"Track" {
        return flatbuffers.decodeTableField(@"tlb".@"Track", 3, @"#self".@"#ref");
    }

    pub fn @"stack"(@"#self": @"ComposableWrapper") ?@"tlb".@"Stack" {
        return flatbuffers.decodeTableField(@"tlb".@"Stack", 4, @"#self".@"#ref");
    }

    pub fn @"warp"(@"#self": @"ComposableWrapper") ?@"tlb".@"Warp" {
        return flatbuffers.decodeTableField(@"tlb".@"Warp", 5, @"#self".@"#ref");
    }

    pub fn @"transition"(@"#self": @"ComposableWrapper") ?@"tlb".@"Transition" {
        return flatbuffers.decodeTableField(@"tlb".@"Transition", 6, @"#self".@"#ref");
    }

    pub fn @"timeline"(@"#self": @"ComposableWrapper") ?@"tlb".@"Timeline" {
        return flatbuffers.decodeTableField(@"tlb".@"Timeline", 7, @"#self".@"#ref");
    }

};

pub const @"DiscretePartitionDomainMap" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[4];
    pub const @"#constructor" = struct {
@"picture": ?@"tlb".@"SampleIndexGenerator" = null, @"audio": ?@"tlb".@"SampleIndexGenerator" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"picture"(@"#self": @"DiscretePartitionDomainMap") ?@"tlb".@"SampleIndexGenerator" {
        return flatbuffers.decodeTableField(@"tlb".@"SampleIndexGenerator", 0, @"#self".@"#ref");
    }

    pub fn @"audio"(@"#self": @"DiscretePartitionDomainMap") ?@"tlb".@"SampleIndexGenerator" {
        return flatbuffers.decodeTableField(@"tlb".@"SampleIndexGenerator", 1, @"#self".@"#ref");
    }

};

pub const @"Domain" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[5];
    pub const @"#constructor" = struct {
@"domain_type": @"tlb".@"DomainType" = @fromBackingInt(0), @"other_name": ?[]const u8 = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"domain_type"(@"#self": @"Domain") @"tlb".@"DomainType" {
        return flatbuffers.decodeEnumField(@"tlb".@"DomainType", 0, @"#self".@"#ref", @fromBackingInt(0));
    }

    pub fn @"other_name"(@"#self": @"Domain") ?flatbuffers.String {
        return flatbuffers.decodeStringField(1, @"#self".@"#ref");
    }

};

pub const @"Gap" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[6];
    pub const @"#constructor" = struct {
@"name": ?[]const u8 = null, @"bounds": ?@"tlb".@"ContinuousBounds" = null, @"markers": ?[]const @"tlb".@"Marker" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"name"(@"#self": @"Gap") ?flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref");
    }

    pub fn @"bounds"(@"#self": @"Gap") ?@"tlb".@"ContinuousBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"ContinuousBounds", 1, @"#self".@"#ref");
    }

    pub fn @"markers"(@"#self": @"Gap") ?flatbuffers.Vector(@"tlb".@"Marker") {
        return flatbuffers.decodeVectorField(@"tlb".@"Marker", 2, @"#self".@"#ref");
    }

};

pub const @"ImageSequenceReference" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[7];
    pub const @"#constructor" = struct {
@"target_url_base": []const u8, @"name_prefix": ?[]const u8 = null, @"name_suffix": ?[]const u8 = null, @"frame_zero_padding": u8 = 0, @"missing_frame_policy": @"tlb".@"MissingFramePolicy" = @fromBackingInt(0), };

    @"#ref": flatbuffers.Ref,

    pub fn @"target_url_base"(@"#self": @"ImageSequenceReference") flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref") orelse
            @panic("missing tlb.ImageSequenceReference.target_url_base field");
    }

    pub fn @"name_prefix"(@"#self": @"ImageSequenceReference") ?flatbuffers.String {
        return flatbuffers.decodeStringField(1, @"#self".@"#ref");
    }

    pub fn @"name_suffix"(@"#self": @"ImageSequenceReference") ?flatbuffers.String {
        return flatbuffers.decodeStringField(2, @"#self".@"#ref");
    }

    pub fn @"frame_zero_padding"(@"#self": @"ImageSequenceReference") u8 {
        return flatbuffers.decodeScalarField(u8, 3, @"#self".@"#ref", 0);
    }

    pub fn @"missing_frame_policy"(@"#self": @"ImageSequenceReference") @"tlb".@"MissingFramePolicy" {
        return flatbuffers.decodeEnumField(@"tlb".@"MissingFramePolicy", 4, @"#self".@"#ref", @fromBackingInt(0));
    }

};

pub const @"IntRate" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[8];
    pub const @"#constructor" = struct {
@"value": u32 = 0, };

    @"#ref": flatbuffers.Ref,

    pub fn @"value"(@"#self": @"IntRate") u32 {
        return flatbuffers.decodeScalarField(u32, 0, @"#self".@"#ref", 0);
    }

};

pub const @"MappingAffine" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[9];
    pub const @"#constructor" = struct {
@"input_bounds_start": f64 = 0, @"input_bounds_end": f64 = 0, @"transform": ?@"tlb".@"AffineTransform1D" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"input_bounds_start"(@"#self": @"MappingAffine") f64 {
        return flatbuffers.decodeScalarField(f64, 0, @"#self".@"#ref", 0);
    }

    pub fn @"input_bounds_end"(@"#self": @"MappingAffine") f64 {
        return flatbuffers.decodeScalarField(f64, 1, @"#self".@"#ref", 0);
    }

    pub fn @"transform"(@"#self": @"MappingAffine") ?@"tlb".@"AffineTransform1D" {
        return flatbuffers.decodeStructField(@"tlb".@"AffineTransform1D", 2, @"#self".@"#ref");
    }

};

pub const @"MappingEmpty" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[10];
    pub const @"#constructor" = struct {
@"defined_range": ?@"tlb".@"ContinuousBounds" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"defined_range"(@"#self": @"MappingEmpty") ?@"tlb".@"ContinuousBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"ContinuousBounds", 0, @"#self".@"#ref");
    }

};

pub const @"MappingLinear" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[11];
    pub const @"#constructor" = struct {
@"input_bounds_start": f64 = 0, @"input_bounds_end": f64 = 0, @"knots": ?[]const @"tlb".@"ControlPoint" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"input_bounds_start"(@"#self": @"MappingLinear") f64 {
        return flatbuffers.decodeScalarField(f64, 0, @"#self".@"#ref", 0);
    }

    pub fn @"input_bounds_end"(@"#self": @"MappingLinear") f64 {
        return flatbuffers.decodeScalarField(f64, 1, @"#self".@"#ref", 0);
    }

    pub fn @"knots"(@"#self": @"MappingLinear") ?flatbuffers.Vector(@"tlb".@"ControlPoint") {
        return flatbuffers.decodeVectorField(@"tlb".@"ControlPoint", 2, @"#self".@"#ref");
    }

};

pub const @"MappingWrapper" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[12];
    pub const @"#constructor" = struct {
@"mapping_type": @"tlb".@"MappingType" = @fromBackingInt(0), @"affine": ?@"tlb".@"MappingAffine" = null, @"linear": ?@"tlb".@"MappingLinear" = null, @"empty": ?@"tlb".@"MappingEmpty" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"mapping_type"(@"#self": @"MappingWrapper") @"tlb".@"MappingType" {
        return flatbuffers.decodeEnumField(@"tlb".@"MappingType", 0, @"#self".@"#ref", @fromBackingInt(0));
    }

    pub fn @"affine"(@"#self": @"MappingWrapper") ?@"tlb".@"MappingAffine" {
        return flatbuffers.decodeTableField(@"tlb".@"MappingAffine", 1, @"#self".@"#ref");
    }

    pub fn @"linear"(@"#self": @"MappingWrapper") ?@"tlb".@"MappingLinear" {
        return flatbuffers.decodeTableField(@"tlb".@"MappingLinear", 2, @"#self".@"#ref");
    }

    pub fn @"empty"(@"#self": @"MappingWrapper") ?@"tlb".@"MappingEmpty" {
        return flatbuffers.decodeTableField(@"tlb".@"MappingEmpty", 3, @"#self".@"#ref");
    }

};

pub const @"Marker" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[13];
    pub const @"#constructor" = struct {
@"name": ?[]const u8 = null, @"marked_range": ?@"tlb".@"ContinuousBounds" = null, @"color": @"tlb".@"MarkerColor" = @fromBackingInt(1), @"comment": ?[]const u8 = null, @"metadata_hash": u64 = 0, };

    @"#ref": flatbuffers.Ref,

    pub fn @"name"(@"#self": @"Marker") ?flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref");
    }

    pub fn @"marked_range"(@"#self": @"Marker") ?@"tlb".@"ContinuousBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"ContinuousBounds", 1, @"#self".@"#ref");
    }

    pub fn @"color"(@"#self": @"Marker") @"tlb".@"MarkerColor" {
        return flatbuffers.decodeEnumField(@"tlb".@"MarkerColor", 2, @"#self".@"#ref", @fromBackingInt(1));
    }

    pub fn @"comment"(@"#self": @"Marker") ?flatbuffers.String {
        return flatbuffers.decodeStringField(3, @"#self".@"#ref");
    }

    pub fn @"metadata_hash"(@"#self": @"Marker") u64 {
        return flatbuffers.decodeScalarField(u64, 4, @"#self".@"#ref", 0);
    }

};

pub const @"MediaReference" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[14];
    pub const @"#constructor" = struct {
@"data_reference_type": @"tlb".@"MediaDataReference" = .NONE, @"bounds": ?@"tlb".@"Bounds" = null, @"domain": ?@"tlb".@"Domain" = null, @"discrete_partition": ?@"tlb".@"SampleIndexGenerator" = null, @"interpolating": @"tlb".@"MediaInterpolationType" = @fromBackingInt(2), };

    @"#ref": flatbuffers.Ref,

    pub fn @"data_reference_type"(@"#self": @"MediaReference") @"tlb".@"MediaDataReference" {
        return flatbuffers.decodeUnionField(@"tlb".@"MediaDataReference", 0, 1, @"#self".@"#ref");
    }

    pub fn @"bounds"(@"#self": @"MediaReference") ?@"tlb".@"Bounds" {
        return flatbuffers.decodeTableField(@"tlb".@"Bounds", 2, @"#self".@"#ref");
    }

    pub fn @"domain"(@"#self": @"MediaReference") ?@"tlb".@"Domain" {
        return flatbuffers.decodeTableField(@"tlb".@"Domain", 3, @"#self".@"#ref");
    }

    pub fn @"discrete_partition"(@"#self": @"MediaReference") ?@"tlb".@"SampleIndexGenerator" {
        return flatbuffers.decodeTableField(@"tlb".@"SampleIndexGenerator", 4, @"#self".@"#ref");
    }

    pub fn @"interpolating"(@"#self": @"MediaReference") @"tlb".@"MediaInterpolationType" {
        return flatbuffers.decodeEnumField(@"tlb".@"MediaInterpolationType", 5, @"#self".@"#ref", @fromBackingInt(2));
    }

};

pub const @"MetadataBlock" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[15];
    pub const @"#constructor" = struct {
@"keys": ?[]const []const u8 = null, @"types": ?[]const @"tlb".@"MetadataType" = null, @"scalars": ?[]const @"tlb".@"PackedScalar" = null, @"string_values": ?[]const []const u8 = null, @"string_indices": ?[]const u32 = null, @"nested_blocks": ?[]const @"tlb".@"MetadataBlock" = null, @"nested_indices": ?[]const u32 = null, @"array_blocks": ?[]const @"tlb".@"MetadataBlock" = null, @"array_indices": ?[]const u32 = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"keys"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(flatbuffers.String) {
        return flatbuffers.decodeVectorField(flatbuffers.String, 0, @"#self".@"#ref");
    }

    pub fn @"types"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(@"tlb".@"MetadataType") {
        return flatbuffers.decodeVectorField(@"tlb".@"MetadataType", 1, @"#self".@"#ref");
    }

    pub fn @"scalars"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(@"tlb".@"PackedScalar") {
        return flatbuffers.decodeVectorField(@"tlb".@"PackedScalar", 2, @"#self".@"#ref");
    }

    pub fn @"string_values"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(flatbuffers.String) {
        return flatbuffers.decodeVectorField(flatbuffers.String, 3, @"#self".@"#ref");
    }

    pub fn @"string_indices"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 4, @"#self".@"#ref");
    }

    pub fn @"nested_blocks"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(@"tlb".@"MetadataBlock") {
        return flatbuffers.decodeVectorField(@"tlb".@"MetadataBlock", 5, @"#self".@"#ref");
    }

    pub fn @"nested_indices"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 6, @"#self".@"#ref");
    }

    pub fn @"array_blocks"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(@"tlb".@"MetadataBlock") {
        return flatbuffers.decodeVectorField(@"tlb".@"MetadataBlock", 7, @"#self".@"#ref");
    }

    pub fn @"array_indices"(@"#self": @"MetadataBlock") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 8, @"#self".@"#ref");
    }

};

pub const @"MetadataMap" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[16];
    pub const @"#constructor" = struct {
@"hashes": ?[]const []const u8 = null, @"block_offsets": ?[]const u32 = null, @"block_lengths": ?[]const u32 = null, @"all_keys": ?[]const []const u8 = null, @"all_types": ?[]const u8 = null, @"all_scalars": ?[]const @"tlb".@"PackedScalar" = null, @"string_values": ?[]const []const u8 = null, @"string_key_indices": ?[]const u32 = null, @"string_value_indices": ?[]const u32 = null, @"nested_blocks": ?[]const @"tlb".@"MetadataBlock" = null, @"nested_key_indices": ?[]const u32 = null, @"nested_block_indices": ?[]const u32 = null, @"wrapped_indices": ?[]const u32 = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"hashes"(@"#self": @"MetadataMap") ?flatbuffers.Vector(flatbuffers.String) {
        return flatbuffers.decodeVectorField(flatbuffers.String, 0, @"#self".@"#ref");
    }

    pub fn @"block_offsets"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 1, @"#self".@"#ref");
    }

    pub fn @"block_lengths"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 2, @"#self".@"#ref");
    }

    pub fn @"all_keys"(@"#self": @"MetadataMap") ?flatbuffers.Vector(flatbuffers.String) {
        return flatbuffers.decodeVectorField(flatbuffers.String, 3, @"#self".@"#ref");
    }

    pub fn @"all_types"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u8) {
        return flatbuffers.decodeVectorField(u8, 4, @"#self".@"#ref");
    }

    pub fn @"all_scalars"(@"#self": @"MetadataMap") ?flatbuffers.Vector(@"tlb".@"PackedScalar") {
        return flatbuffers.decodeVectorField(@"tlb".@"PackedScalar", 5, @"#self".@"#ref");
    }

    pub fn @"string_values"(@"#self": @"MetadataMap") ?flatbuffers.Vector(flatbuffers.String) {
        return flatbuffers.decodeVectorField(flatbuffers.String, 6, @"#self".@"#ref");
    }

    pub fn @"string_key_indices"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 7, @"#self".@"#ref");
    }

    pub fn @"string_value_indices"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 8, @"#self".@"#ref");
    }

    pub fn @"nested_blocks"(@"#self": @"MetadataMap") ?flatbuffers.Vector(@"tlb".@"MetadataBlock") {
        return flatbuffers.decodeVectorField(@"tlb".@"MetadataBlock", 9, @"#self".@"#ref");
    }

    pub fn @"nested_key_indices"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 10, @"#self".@"#ref");
    }

    pub fn @"nested_block_indices"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 11, @"#self".@"#ref");
    }

    pub fn @"wrapped_indices"(@"#self": @"MetadataMap") ?flatbuffers.Vector(u32) {
        return flatbuffers.decodeVectorField(u32, 12, @"#self".@"#ref");
    }

};

pub const @"NullReference" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[17];
    pub const @"#constructor" = struct {
};

    @"#ref": flatbuffers.Ref,

};

pub const @"RationalRate" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[18];
    pub const @"#constructor" = struct {
@"num": u32 = 0, @"den": u32 = 0, };

    @"#ref": flatbuffers.Ref,

    pub fn @"num"(@"#self": @"RationalRate") u32 {
        return flatbuffers.decodeScalarField(u32, 0, @"#self".@"#ref", 0);
    }

    pub fn @"den"(@"#self": @"RationalRate") u32 {
        return flatbuffers.decodeScalarField(u32, 1, @"#self".@"#ref", 0);
    }

};

pub const @"SampleIndexGenerator" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[19];
    pub const @"#constructor" = struct {
@"sample_rate_hz_type": @"tlb".@"RateSpecifier" = .NONE, @"start_index": i64 = 0, };

    @"#ref": flatbuffers.Ref,

    pub fn @"sample_rate_hz_type"(@"#self": @"SampleIndexGenerator") @"tlb".@"RateSpecifier" {
        return flatbuffers.decodeUnionField(@"tlb".@"RateSpecifier", 0, 1, @"#self".@"#ref");
    }

    pub fn @"start_index"(@"#self": @"SampleIndexGenerator") i64 {
        return flatbuffers.decodeScalarField(i64, 2, @"#self".@"#ref", 0);
    }

};

pub const @"SignalGenerator" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[20];
    pub const @"#constructor" = struct {
@"frequency_hz": u32 = 0, @"amplitude": f32 = 1, @"duration_s": f64 = 0, @"signal": @"tlb".@"Signal" = @fromBackingInt(0), };

    @"#ref": flatbuffers.Ref,

    pub fn @"frequency_hz"(@"#self": @"SignalGenerator") u32 {
        return flatbuffers.decodeScalarField(u32, 0, @"#self".@"#ref", 0);
    }

    pub fn @"amplitude"(@"#self": @"SignalGenerator") f32 {
        return flatbuffers.decodeScalarField(f32, 1, @"#self".@"#ref", 1);
    }

    pub fn @"duration_s"(@"#self": @"SignalGenerator") f64 {
        return flatbuffers.decodeScalarField(f64, 2, @"#self".@"#ref", 0);
    }

    pub fn @"signal"(@"#self": @"SignalGenerator") @"tlb".@"Signal" {
        return flatbuffers.decodeEnumField(@"tlb".@"Signal", 3, @"#self".@"#ref", @fromBackingInt(0));
    }

};

pub const @"SignalReference" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[21];
    pub const @"#constructor" = struct {
@"signal_generator": ?@"tlb".@"SignalGenerator" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"signal_generator"(@"#self": @"SignalReference") ?@"tlb".@"SignalGenerator" {
        return flatbuffers.decodeTableField(@"tlb".@"SignalGenerator", 0, @"#self".@"#ref");
    }

};

pub const @"Stack" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[22];
    pub const @"#constructor" = struct {
@"name": ?[]const u8 = null, @"bounds": ?@"tlb".@"ContinuousBounds" = null, @"children": ?[]const @"tlb".@"ComposableWrapper" = null, @"markers": ?[]const @"tlb".@"Marker" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"name"(@"#self": @"Stack") ?flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref");
    }

    pub fn @"bounds"(@"#self": @"Stack") ?@"tlb".@"ContinuousBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"ContinuousBounds", 1, @"#self".@"#ref");
    }

    pub fn @"children"(@"#self": @"Stack") ?flatbuffers.Vector(@"tlb".@"ComposableWrapper") {
        return flatbuffers.decodeVectorField(@"tlb".@"ComposableWrapper", 2, @"#self".@"#ref");
    }

    pub fn @"markers"(@"#self": @"Stack") ?flatbuffers.Vector(@"tlb".@"Marker") {
        return flatbuffers.decodeVectorField(@"tlb".@"Marker", 3, @"#self".@"#ref");
    }

};

pub const @"Timeline" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[23];
    pub const @"#constructor" = struct {
@"schema_version": u32 = 2, @"name": ?[]const u8 = null, @"tracks": ?@"tlb".@"Stack" = null, @"presentation_discrete_partitions": ?@"tlb".@"DiscretePartitionDomainMap" = null, @"metadata_map": ?@"tlb".@"MetadataMap" = null, @"markers": ?[]const @"tlb".@"Marker" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"schema_version"(@"#self": @"Timeline") u32 {
        return flatbuffers.decodeScalarField(u32, 0, @"#self".@"#ref", 2);
    }

    pub fn @"name"(@"#self": @"Timeline") ?flatbuffers.String {
        return flatbuffers.decodeStringField(1, @"#self".@"#ref");
    }

    pub fn @"tracks"(@"#self": @"Timeline") ?@"tlb".@"Stack" {
        return flatbuffers.decodeTableField(@"tlb".@"Stack", 2, @"#self".@"#ref");
    }

    pub fn @"presentation_discrete_partitions"(@"#self": @"Timeline") ?@"tlb".@"DiscretePartitionDomainMap" {
        return flatbuffers.decodeTableField(@"tlb".@"DiscretePartitionDomainMap", 3, @"#self".@"#ref");
    }

    pub fn @"metadata_map"(@"#self": @"Timeline") ?@"tlb".@"MetadataMap" {
        return flatbuffers.decodeTableField(@"tlb".@"MetadataMap", 4, @"#self".@"#ref");
    }

    pub fn @"markers"(@"#self": @"Timeline") ?flatbuffers.Vector(@"tlb".@"Marker") {
        return flatbuffers.decodeVectorField(@"tlb".@"Marker", 5, @"#self".@"#ref");
    }

};

pub const @"Topology" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[24];
    pub const @"#constructor" = struct {
@"mappings": ?[]const @"tlb".@"MappingWrapper" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"mappings"(@"#self": @"Topology") ?flatbuffers.Vector(@"tlb".@"MappingWrapper") {
        return flatbuffers.decodeVectorField(@"tlb".@"MappingWrapper", 0, @"#self".@"#ref");
    }

};

pub const @"Track" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[25];
    pub const @"#constructor" = struct {
@"name": ?[]const u8 = null, @"bounds": ?@"tlb".@"ContinuousBounds" = null, @"children": ?[]const @"tlb".@"ComposableWrapper" = null, @"markers": ?[]const @"tlb".@"Marker" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"name"(@"#self": @"Track") ?flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref");
    }

    pub fn @"bounds"(@"#self": @"Track") ?@"tlb".@"ContinuousBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"ContinuousBounds", 1, @"#self".@"#ref");
    }

    pub fn @"children"(@"#self": @"Track") ?flatbuffers.Vector(@"tlb".@"ComposableWrapper") {
        return flatbuffers.decodeVectorField(@"tlb".@"ComposableWrapper", 2, @"#self".@"#ref");
    }

    pub fn @"markers"(@"#self": @"Track") ?flatbuffers.Vector(@"tlb".@"Marker") {
        return flatbuffers.decodeVectorField(@"tlb".@"Marker", 3, @"#self".@"#ref");
    }

};

pub const @"Transition" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[26];
    pub const @"#constructor" = struct {
@"name": ?[]const u8 = null, @"container": ?@"tlb".@"Stack" = null, @"kind": []const u8, @"bounds": ?@"tlb".@"ContinuousBounds" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"name"(@"#self": @"Transition") ?flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref");
    }

    pub fn @"container"(@"#self": @"Transition") ?@"tlb".@"Stack" {
        return flatbuffers.decodeTableField(@"tlb".@"Stack", 1, @"#self".@"#ref");
    }

    pub fn @"kind"(@"#self": @"Transition") flatbuffers.String {
        return flatbuffers.decodeStringField(2, @"#self".@"#ref") orelse
            @panic("missing tlb.Transition.kind field");
    }

    pub fn @"bounds"(@"#self": @"Transition") ?@"tlb".@"ContinuousBounds" {
        return flatbuffers.decodeStructField(@"tlb".@"ContinuousBounds", 3, @"#self".@"#ref");
    }

};

pub const @"URIReference" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[27];
    pub const @"#constructor" = struct {
@"target_uri": []const u8, };

    @"#ref": flatbuffers.Ref,

    pub fn @"target_uri"(@"#self": @"URIReference") flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref") orelse
            @panic("missing tlb.URIReference.target_uri field");
    }

};

pub const @"Warp" = struct {
    pub const @"#kind" = flatbuffers.Kind.Table;
    pub const @"#root" = &@"#schema";
    pub const @"#type" = &@"#schema".tables[28];
    pub const @"#constructor" = struct {
@"name": ?[]const u8 = null, @"child": ?@"tlb".@"ComposableWrapper" = null, @"transform": ?@"tlb".@"Topology" = null, };

    @"#ref": flatbuffers.Ref,

    pub fn @"name"(@"#self": @"Warp") ?flatbuffers.String {
        return flatbuffers.decodeStringField(0, @"#self".@"#ref");
    }

    pub fn @"child"(@"#self": @"Warp") ?@"tlb".@"ComposableWrapper" {
        return flatbuffers.decodeTableField(@"tlb".@"ComposableWrapper", 1, @"#self".@"#ref");
    }

    pub fn @"transform"(@"#self": @"Warp") ?@"tlb".@"Topology" {
        return flatbuffers.decodeTableField(@"tlb".@"Topology", 2, @"#self".@"#ref");
    }

};

};
