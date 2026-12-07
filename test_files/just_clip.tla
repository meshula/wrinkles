.schema_version = 2,
.name = "Clip-001",
.tracks = .{
    .children = [
        .track(.{
            .name = "Track-001",
            .children = [
                .clip(.{
                    .name = "Clip-001",
                    .bounds_s = .discrete([0, 3]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/titles.mov",
                        }),
                        .bounds_s = .discrete([12, 20]),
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
