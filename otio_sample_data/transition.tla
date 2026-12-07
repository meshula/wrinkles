.schema_version = 2,
.name = "Figure 2 - Transitions",
.tracks = .{
    .name = "tracks",
    .children = [
        .track(.{
            .children = [
                .clip(.{
                    .name = "Clip-001",
                    .bounds_s = .discrete([3, 6]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/titles.mov",
                        }),
                        .bounds_s = .discrete([0, 8]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .clip(.{
                    .name = "Clip-002",
                    .bounds_s = .discrete([2, 8]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/wind-up.mov",
                        }),
                        .bounds_s = .discrete([0, 9]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .transition(.{
                    .container = .{
                        .children = [],
                    },
                    .name = "Transition",
                    .kind = "SMPTE_Dissolve",
                }),
                .clip(.{
                    .name = "Clip-003",
                    .bounds_s = .discrete([3, 7]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/punchline.mov",
                        }),
                        .bounds_s = .discrete([1, 11]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .clip(.{
                    .name = "Clip-004",
                    .bounds_s = .continuous([4.166666666666667, 4.416666666666667]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/credits.mov",
                        }),
                        .bounds_s = .continuous([4.166666666666667, 4.416666666666667]),
                        .domain = .picture,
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
