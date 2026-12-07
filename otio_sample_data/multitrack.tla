.schema_version = 2,
.name = "OTIO TEST - multitrack.Exported.01",
.tracks = .{
    .name = "NestedScope",
    .children = [
        .track(.{
            .name = "Sequence",
            .children = [
                .clip(.{
                    .name = "tech.fux (loop)-HD.mp4",
                    .bounds_s = .discrete([0, 720]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .gap(.{
                    .name = "Filler",
                    .bounds_s = [0, 3.4583333333333335],
                }),
                .clip(.{
                    .name = "out-b (loop)-HD.mp4",
                    .bounds_s = .discrete([0, 722]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .gap(.{
                    .name = "Filler 2",
                    .bounds_s = [0, 18],
                }),
                .clip(.{
                    .name = "brokchrd (loop)-HD.mp4",
                    .bounds_s = .discrete([0, 720]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .gap(.{
                    .name = "Filler 3",
                    .bounds_s = [0, 25.208333333333332],
                }),
            ],
        }),
        .track(.{
            .name = "Sequence 2",
            .children = [
                .gap(.{
                    .name = "ScopeReference",
                    .bounds_s = [0, 20.083333333333332],
                }),
                .clip(.{
                    .name = "t-hawk (loop)-HD.mp4",
                    .bounds_s = .discrete([0, 480]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .gap(.{
                    .name = "ScopeReference 2",
                    .bounds_s = [0, 96.66666666666667],
                }),
            ],
        }),
        .track(.{
            .name = "Sequence 3",
            .children = [
                .gap(.{
                    .name = "ScopeReference 3",
                    .bounds_s = [0, 49.916666666666664],
                }),
                .clip(.{
                    .name = "KOLL-HD.mp4",
                    .bounds_s = .discrete([0, 640]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                }),
                .gap(.{
                    .name = "ScopeReference 4",
                    .bounds_s = [0, 60.166666666666664],
                }),
            ],
        }),
    ],
},
.discrete_space_partitions = .{
    .presentation = .{
    },
},
