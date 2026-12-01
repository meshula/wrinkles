.schema_version = 2,
.name = "Linear Curve",
.tracks = .{
    .children = [
        .track(.{
            .name = "Track-001",
            .children = [
                .warp(.{
                    .name = "Linear Curve",
                    .child = .clip(.{
                        .name = "Clip-001",
                        .bounds_s = .discrete([0, 10]),
                        .media = .{
                            .data_reference = .uri(.{
                                .target_uri = "file:///folder/titles.mov",
                            }),
                            .bounds_s = .discrete([1, 9]),
                            .domain = .picture,
                            .discrete_partition = .{
                                .sample_rate_hz = .Integer(1),
                            },
                        },
                    }),
                    .transform = .{
                        .mappings = [
                            .linear(.{
                                .input_to_output_curve = .{
                                    .knots = [
                                        [0, 0],
                                        [1, 1],
                                        [1.25, 1.6],
                                        [2, 4],
                                    ],
                                },
                            }),
                        ],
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
