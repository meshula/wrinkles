//! Zig bindings for libsamplerate.

pub const SRC_SINC_BEST_QUALITY: c_int = 0;
pub const SRC_SINC_MEDIUM_QUALITY: c_int = 1;
pub const SRC_SINC_FASTEST: c_int = 2;
pub const SRC_ZERO_ORDER_HOLD: c_int = 3;
pub const SRC_LINEAR: c_int = 4;

/// Opaque converter state created by `src_new` and freed by `src_delete`.
pub const SRC_STATE = opaque {};

/// Conversion parameters for `src_simple` and `src_process`.
/// Each frame contains one sample per channel. The interleaved input and
/// output buffers must not overlap.
pub const SRC_DATA = extern struct {
    /// Input buffer containing `input_frames * channels` samples.
    data_in: [*]const f32 = undefined,
    /// Output storage for `output_frames * channels` samples.
    data_out: [*]f32 = undefined,
    /// Number of input frames available.
    input_frames: c_long = 0,
    /// Capacity of the output buffer in frames.
    output_frames: c_long = 0,
    /// Number of input frames consumed by this call.
    input_frames_used: c_long = 0,
    /// Number of output frames written by this call.
    output_frames_gen: c_long = 0,
    /// Set to 1 for the final input block and 0 while more input remains.
    end_of_input: c_int = 0,
    /// Output sample rate divided by input sample rate.
    src_ratio: f64 = 0,
};

/// Create a converter for the given channel count and `SRC_*` converter type.
/// On failure, return null and write the error code to `error` if supplied.
pub extern fn src_new(
    converter_type: c_int,
    channels: c_int,
    @"error": ?*c_int,
) ?*SRC_STATE;

/// Free the converter and its internal allocations. Always returns null.
pub extern fn src_delete(
    state: ?*SRC_STATE,
) ?*SRC_STATE;

/// Convert a block of audio, retaining state across calls. Check
/// `input_frames_used` and `output_frames_gen` for progress.
/// Returns zero on success or a nonzero error code.
pub extern fn src_process(
    state: ?*SRC_STATE,
    data: *SRC_DATA,
) c_int;

/// Convert one buffer at a fixed ratio without prior initialization.
/// Sets `end_of_input` to 1. Use `src_process` for successive blocks.
/// Returns zero on success or a nonzero error code.
pub extern fn src_simple(
    data: *SRC_DATA,
    converter_type: c_int,
    channels: c_int,
) c_int;

/// Set the ratio immediately, bypassing the gradual transition between
/// blocks. Returns zero on success or a nonzero error code.
pub extern fn src_set_ratio(
    state: ?*SRC_STATE,
    new_ratio: f64,
) c_int;

/// Reset the converter for a new stream while preserving its quality
/// settings and allocations. Returns zero on success or a nonzero error code.
pub extern fn src_reset(
    state: ?*SRC_STATE,
) c_int;

/// Return the error code stored in the converter, or zero for a null state.
pub extern fn src_error(
    state: ?*SRC_STATE,
) c_int;

/// Return the message for a known libsamplerate error code. Pass only
/// known codes because the C library returns null for unknown codes and
/// this binding declares a non-null result.
pub extern fn src_strerror(
    @"error": c_int,
) [*:0]const u8;

/// Return the converter name, or null for an unknown converter type.
pub extern fn src_get_name(
    converter_type: c_int,
) ?[*:0]const u8;

/// Return the converter description, or null for an unknown converter type.
pub extern fn src_get_description(
    converter_type: c_int,
) ?[*:0]const u8;

/// Return the package and version string compiled into the library.
pub extern fn src_get_version(
) [*:0]const u8;
