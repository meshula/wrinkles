.schema_version = 2,
.name = "Simple Cut with Media Reference",
.tracks = .{
    .children = [
        .track(.{
            .name = "Video Track",
            .children = [
                .clip(.{
                    .name = "App Screenshot",
                    .bounds_s = .continuous([0, 5]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "../app.png",
                        }),
                        .bounds_s = .continuous([0, 5]),
                        .domain = .picture,
                    },
                }),
                .clip(.{
                    .name = "Second Clip",
                    .bounds_s = .continuous([5, 10]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "file:///folder/other_clip.mov",
                        }),
                        .bounds_s = .continuous([0, 5]),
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
