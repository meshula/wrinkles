.schema_version = 2,
.name = "transition_test",
.tracks = .{
    .name = "tracks",
    .children = [
        .track(.{
            .name = "Track-001",
            .children = [
                .gap(.{
                    .name = "Gap A",
                    .bounds_s = [0, 0.3333333333333333],
                }),
                .clip(.{
                    .name = "Clip-001",
                    .bounds_s = .discrete([3, 6]),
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
                    .name = "Dissolve",
                    .kind = "SMPTE_Dissolve",
                }),
                .gap(.{
                    .name = "Gap B",
                    .bounds_s = [0, 0.3333333333333333],
                }),
            ],
        }),
    ],
},
.discrete_space_partitions = .{
    .presentation = .{
    },
},
