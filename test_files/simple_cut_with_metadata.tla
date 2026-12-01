.schema_version = 2,
.name = "Figure 1 - Simple Cut List With Metadata",
.metadata_map = {
    "60a21628b1b6435c": {
        "clip_info": {
            "scene": "001",
            "take": "1",
            "camera": "A",
        },
        "colorist_notes": "Apply warm grade",
    },
    "c3cd6e548c55e70d": {
        "clip_info": {
            "scene": "002",
            "take": "3",
            "camera": "B",
        },
        "colorist_notes": "Match to previous shot",
    },
    "89985eb24429a28b": {
        "clip_info": {
            "scene": "003",
            "take": "2",
            "camera": "A",
        },
        "colorist_notes": "Boost shadows",
    },
    "29eb1da155a35e2c": {
        "clip_info": {
            "scene": "credits",
            "take": "1",
            "camera": "static",
        },
        "colorist_notes": "Use standard credits grade",
    },
},
.tracks = .{
    .name = "tracks",
    .children = [
        .track(.{
            .name = "Track-001",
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
                    .metadata_hash = "60a21628b1b6435c",
                }),
                .clip(.{
                    .name = "Clip-002",
                    .bounds_s = .discrete([2, 8]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/wind-up.mov",
                        }),
                        .bounds_s = .discrete([0, 8]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "c3cd6e548c55e70d",
                }),
                .clip(.{
                    .name = "Clip-003",
                    .bounds_s = .discrete([0, 4]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/punchline.mov",
                        }),
                        .bounds_s = .discrete([0, 8]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "89985eb24429a28b",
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
                    .metadata_hash = "29eb1da155a35e2c",
                }),
            ],
        }),
    ],
},
.discrete_space_partitions = .{
    .presentation = .{
    },
},
