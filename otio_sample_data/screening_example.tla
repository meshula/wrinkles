.schema_version = 2,
.name = "Example_Screening.01",
.metadata_map = {
    "1036f3ff20172348": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_501.LAY3.01"],
            "reel": "ZZ100_50",
        },
    },
    "76e180828619cae9": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_502A.LAY3.02"],
            "reel": "ZZ100_50",
        },
    },
    "77a058a8629ac774": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_503A.LAY1.01"],
            "reel": "ZZ100_50",
        },
    },
    "b64fb1ef6e229625": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_504C.LAY1.02"],
            "reel": "ZZ100_50",
        },
    },
    "e5aadcecc5f78791": {
        "cmx_3600": {
            "color": "RED",
        },
    },
    "64eb998338d85c89": {
        "cmx_3600": {
            "color": "PINK",
        },
    },
    "e1e74889236eaa0a": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_504B.LAY1.02"],
            "reel": "ZZ100_50",
        },
    },
    "f60811bb554eaada": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_507C.LAY2.01"],
            "reel": "ZZ100_50",
        },
    },
    "e7082bda864c141d": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_508.LAY2.02"],
            "reel": "ZZ100_50",
        },
    },
    "9a27de72e025c8fb": {
        "cmx_3600": {
            "color": "GREEN",
        },
    },
    "f4e0a0aec83b9881": {
        "cmx_3600": {
            "comments": ["SOURCE FILE: ZZ100_510.LAY1.02"],
            "reel": "ZZ100_51",
        },
    },
    "81a2d282fd36139d": {
        "cmx_3600": {
            "comments": ["AVX2 EFFECT, RESIZE", "SOURCE FILE: ZZ100_510B.LAY1.02"],
            "reel": "ZZ100_51",
        },
    },
},
.tracks = .{
    .name = "tracks",
    .children = [
        .track(.{
            .name = "V",
            .children = [
                .clip(.{
                    .name = "ZZ100_501 (LAY3)",
                    .bounds_s = .discrete([86501, 86532]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "1036f3ff20172348",
                }),
                .clip(.{
                    .name = "ZZ100_502A (LAY3)",
                    .bounds_s = .discrete([86557, 86607]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "76e180828619cae9",
                }),
                .clip(.{
                    .name = "ZZ100_503A (LAY1)",
                    .bounds_s = .discrete([86601, 86629]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "77a058a8629ac774",
                }),
                .clip(.{
                    .name = "ZZ100_504C (LAY1)",
                    .bounds_s = .discrete([86641, 86756]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "b64fb1ef6e229625",
                    .markers = [
                        .{
                            .name = "ANIM FIX NEEDED",
                            .marked_range = [3601.5833333333335, 3601.5833333333335],
                            .metadata_hash = "e5aadcecc5f78791",
                        },
                        .{
                            .name = "ANIM FIX NEEDED",
                            .marked_range = [3602.5833333333335, 3602.5833333333335],
                            .metadata_hash = "64eb998338d85c89",
                        },
                    ],
                }),
                .clip(.{
                    .name = "ZZ100_504B (LAY1)",
                    .bounds_s = .discrete([86753, 86854]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "e1e74889236eaa0a",
                }),
                .clip(.{
                    .name = "ZZ100_507C (LAY2)",
                    .bounds_s = .discrete([86501, 86662]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "f60811bb554eaada",
                }),
                .clip(.{
                    .name = "ZZ100_508 (LAY2)",
                    .bounds_s = .discrete([86628, 86798]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "e7082bda864c141d",
                    .markers = [
                        .{
                            .marked_range = [3615.5416666666665, 3615.5416666666665],
                            .metadata_hash = "9a27de72e025c8fb",
                        },
                    ],
                }),
                .clip(.{
                    .name = "ZZ100_510 (LAY1)",
                    .bounds_s = .discrete([86722, 86858]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "f4e0a0aec83b9881",
                }),
                .clip(.{
                    .name = "ZZ100_510B (LAY1)",
                    .bounds_s = .discrete([86501, 86758]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .picture,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(24),
                        },
                    },
                    .metadata_hash = "81a2d282fd36139d",
                }),
            ],
        }),
    ],
},
.discrete_space_partitions = .{
    .presentation = .{
    },
},
