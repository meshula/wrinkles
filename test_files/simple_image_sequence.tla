.schema_version = 2,
.name = "simple_image_sequence",
.tracks = .{
    .name = "tracks",
    .children = [
        .track(.{
            .name = "Video Track",
            .children = [
                .clip(.{
                    .name = "Image Sequence Clip",
                    .bounds_s = .discrete([1001, 1049]),
                    .media = .{
                        .data_reference = .image_sequence(.{
                            .target_url_base = "/renders/shot_010/",
                            .name_prefix = "frame_",
                            .name_suffix = ".exr",
                            .frame_zero_padding = 4,
                            .missing_frame_policy = .hold,
                        }),
                        .bounds_s = .discrete([2002, 2102]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                            .start_index = 1001,
                        },
                    },
                }),
            ],
        }),
    ],
},
.discrete_space_partitions = .{
    .presentation = .{
    },
},
