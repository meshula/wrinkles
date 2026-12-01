.schema_version = 2,
.name = "Mixed Video and Audio Tracks",
.tracks = .{
    .children = [
        .track(.{
            .name = "Video Track 1",
            .children = [
                .clip(.{
                    .name = "video_clip_1.mp4",
                    .bounds_s = .discrete([0, 120]),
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
        .track(.{
            .name = "Video Track 2",
            .children = [
                .clip(.{
                    .name = "video_clip_2.mp4",
                    .bounds_s = .discrete([0, 120]),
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
        .track(.{
            .name = "Video Track 3",
            .children = [
                .clip(.{
                    .name = "video_clip_3.mp4",
                    .bounds_s = .discrete([0, 120]),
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
        .track(.{
            .name = "Video Track 4",
            .children = [
                .clip(.{
                    .name = "video_clip_4.mp4",
                    .bounds_s = .discrete([0, 120]),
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
        .track(.{
            .name = "Audio Track 1",
            .children = [
                .clip(.{
                    .name = "audio_clip_1.wav",
                    .bounds_s = .discrete([0, 240000]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .audio,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(48000),
                        },
                    },
                }),
            ],
        }),
        .track(.{
            .name = "Audio Track 2",
            .children = [
                .clip(.{
                    .name = "audio_clip_2.wav",
                    .bounds_s = .discrete([0, 240000]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .audio,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(48000),
                        },
                    },
                }),
            ],
        }),
        .track(.{
            .name = "Audio Track 3",
            .children = [
                .clip(.{
                    .name = "audio_clip_3.wav",
                    .bounds_s = .discrete([0, 240000]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .audio,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(48000),
                        },
                    },
                }),
            ],
        }),
        .track(.{
            .name = "Audio Track 4",
            .children = [
                .clip(.{
                    .name = "audio_clip_4.wav",
                    .bounds_s = .discrete([0, 240000]),
                    .media = .{
                        .data_reference = .null,
                        .domain = .audio,
                        .discrete_partition = .{
                            .sample_rate_hz = .Integer(48000),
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
