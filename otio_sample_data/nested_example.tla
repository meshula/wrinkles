.schema_version = 2,
.name = "My Timeline",
.tracks = .{
    .name = "Top Level Stack",
    .children = [
        .track(.{
            .name = "Top Level Track",
            .children = [
                .clip(.{
                    .name = "Normal Clip 1",
                    .bounds_s = .discrete([135, 373]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .stack(.{
                    .name = "Nested Stack 1",
                    .children = [
                        .clip(.{
                            .name = "Clip Inside A Stack 1",
                            .bounds_s = .discrete([373, 410]),
                            .media = .{
                                .data_reference = .null,
                                .domain = .picture,
                                .discrete_partition = .{
                                    .sample_rate_hz = .Integer(24),
                                },
                            },
                        }),
                    ],
                }),
                .clip(.{
                    .name = "Normal Clip 2",
                    .bounds_s = .discrete([101, 134]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .stack(.{
                    .name = "Nested Stack 2 (with effects)",
                    .children = [
                        .clip(.{
                            .name = "Clip Inside A Stack 2",
                            .bounds_s = .discrete([429, 453]),
                            .media = .{
                                .data_reference = .null,
                                .domain = .picture,
                                .discrete_partition = .{
                                    .sample_rate_hz = .Integer(24),
                                },
                            },
                        }),
                    ],
                }),
                .clip(.{
                    .name = "Normal Clip 3",
                    .bounds_s = .discrete([179, 242]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .track(.{
                    .name = "Nested Track",
                    .children = [
                        .clip(.{
                            .name = "Clip Inside A Track",
                            .bounds_s = .discrete([471, 472]),
                            .media = .{
                                .data_reference = .null,
                                .domain = .picture,
                                .discrete_partition = .{
                                    .sample_rate_hz = .Integer(24),
                                },
                            },
                        }),
                    ],
                }),
                .clip(.{
                    .name = "Normal Clip 4",
                    .bounds_s = .discrete([135, 373]),
                    .media = .{
                        .data_reference = .null,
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
