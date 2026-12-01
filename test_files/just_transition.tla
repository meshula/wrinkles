.schema_version = 2,
.name = "tracks",
.tracks = .{
    .children = [
        .track(.{
            .name = "tracks",
            .children = [
                .clip(.{
                    .name = "Clip-001",
                    .bounds_s = .discrete([0, 24]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/titles.mov",
                        }),
                        .bounds_s = .discrete([0, 24]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .transition(.{
                    .container = .{
                        .name = "tracks",
                        .children = [
                            .clip(.{
                                .name = "Clip-001",
                                .bounds_s = .discrete([24, 48]),
                                .media = .{
                                    .data_reference = .uri(.{
                                        .target_uri = "file:///folder/titles.mov",
                                    }),
                                    .bounds_s = .discrete([0, 48]),
                                    .domain = .picture,
                                    .discrete_partition = .{
                                        .sample_rate_hz = .Integer(24),
                                    },
                                },
                            }),
                            .clip(.{
                                .name = "Clip-002",
                                .bounds_s = .discrete([0, 24]),
                                .media = .{
                                    .data_reference = .uri(.{
                                        .target_uri = "file:///folder/wind-up.mov",
                                    }),
                                    .bounds_s = .discrete([0, 24]),
                                    .domain = .picture,
                                    .discrete_partition = .{
                                        .sample_rate_hz = .Integer(24),
                                    },
                                },
                            }),
                        ],
                    },
                    .name = "A to B",
                    .kind = "Cross Dissolve",
                }),
                .clip(.{
                    .name = "Clip-002",
                    .bounds_s = .discrete([24, 48]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/wind-up.mov",
                        }),
                        .bounds_s = .discrete([24, 48]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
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
