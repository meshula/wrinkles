.schema_version = 2,
.name = "testdata",
.metadata_map = {
    "45a0dc3a3258bef7": {
        "int_test": {
            "maxint32": 2147483647,
            "minint32": -2147483647,
            "smallest_int64": 2147483648,
            "neg_smallest_int64": -2147483648,
            "verybig": 3450100000,
            "negverybig": -3450100000,
            "int128": 170141183460469230000000000000000000000.0,
            "int256": 57896044618658100000000000000000000000000000000000000000000000000000000000000.0,
        },
        "float": {
            "double": 1.1,
            "floatinf": inf,
            "floatneginf": -inf,
            "floatnan": nan,
        },
        "unicode": {
            "utf8": "Viel glück und hab spaß!",
        },
    },
},
.tracks = .{
    .name = "tracks",
    .children = [
        .track(.{
            .children = [
                .clip(.{
                    .name = "black",
                    .bounds_s = .discrete([1, 25]),
                    .media = .{
                        .data_reference = .uri(.{
                            .target_uri = "black.mov",
                        }),
                        .bounds_s = .discrete([1, 241]),
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "45a0dc3a3258bef7",
                }),
            ],
        }),
    ],
},
.discrete_space_partitions = .{
    .presentation = .{
    },
},
