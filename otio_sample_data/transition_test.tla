.schema_version = 2,
.name = "transition_test",
.tracks = .{
    .name = "tracks",
    .children = [
        .track(.{
            .name = "Sequence1",
            .children = [
                .transition(.{
                    .container = .{
                        .children = [],
                    },
                    .name = "t0",
                    .kind = "SMPTE_Dissolve",
                }),
                .clip(.{
                    .name = "A",
                    .bounds_s = .discrete([0, 50]),
                    .media = .{
                        .data_reference = .null,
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
                    .name = "t1",
                    .kind = "SMPTE_Dissolve",
                }),
                .clip(.{
                    .name = "B",
                    .bounds_s = .discrete([0, 50]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .clip(.{
                    .name = "C",
                    .bounds_s = .discrete([0, 50]),
                    .media = .{
                        .data_reference = .null,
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
                    .name = "t3",
                    .kind = "SMPTE_Dissolve",
                }),
            ],
        }),
    ],
},
.discrete_space_partitions = .{
    .presentation = .{
    },
},
