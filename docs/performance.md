# Performance Measurements

- **Generated:** 2026-12-01 11:00:55
- **Platform:** darwin
- **Build:** ReleaseFast
- **OTIO v1 baseline:** python otiocat
- **OTIO v1 version:** 0.18.1
- **Local test files:** `measure_performance.local.txt`

## File Sizes

| File | Format | Total | Timeline Data | Metadata |
|------|--------|-------|---------------|----------|
| production_1 | .otio | 18.20MB | - | - |
| production_1 | .tla | 6.49MB | - | - |
| production_1 | .tlb | 4.19MB | 2.92MB | 1.27MB |
| production_2 | .otio | 178.44MB | - | - |
| production_2 | .tla | 77.27MB | - | - |
| production_2 | .tlb | 96.95MB | 8.18MB | 88.77MB |
| premiere_example | .otio | 112.0KB | - | - |
| premiere_example | .tla | 25.7KB | - | - |
| premiere_example | .tlb | 35.8KB | 5.4KB | 30.4KB |
| screening_example | .otio | 19.5KB | - | - |
| screening_example | .tla | 7.1KB | - | - |
| screening_example | .tlb | 7.3KB | 2.6KB | 4.8KB |

## Baseline Read Performance (OTIO v1, python)

Time for `otiocat <file>.otio > /dev/null` (median of 5 runs).

| File | Format | Size | Read Time |
|------|--------|------|-----------|
| production_1 | .otio | 18.20MB | 318.4ms |
| production_2 | .otio | 178.44MB | 2.29s |
| premiere_example | .otio | 112.0KB | 129.8ms |
| screening_example | .otio | 19.5KB | 128.0ms |

## Read Performance

Time to read and convert to TLA format (median of 5 runs).
"vs OTIO v1" is the speedup of the with-metadata read relative to
the python otiocat baseline above (higher is faster).

| File | Format | Size | With Metadata | Without Metadata | Speedup | vs OTIO v1 |
|------|--------|------|---------------|------------------|---------|------------|
| production_1 | .tla | 6.49MB | 32.5ms | 21.2ms | 1.53x | 9.80x |
| production_1 | .tlb | 4.19MB | 30.2ms | 18.8ms | 1.61x | 10.54x |
| production_2 | .tla | 77.27MB | 450.2ms | 113.0ms | 3.98x | 5.08x |
| production_2 | .tlb | 96.95MB | 396.6ms | 57.6ms | 6.89x | 5.77x |
| premiere_example | .tla | 25.7KB | 5.0ms | 5.0ms | 1.01x | 25.77x |
| premiere_example | .tlb | 35.8KB | 5.5ms | 5.4ms | 1.03x | 23.42x |
| screening_example | .tla | 7.1KB | 5.3ms | 5.6ms | 0.95x | 24.05x |
| screening_example | .tlb | 7.3KB | 5.0ms | 5.7ms | 0.89x | 25.56x |

## Write Performance

Time to write from TLA source (median of 5 runs).
"Target Size" is the size of the existing (with-metadata) target
file next to the source, if there is one.

| File | Target | Source Size | Target Size | With Metadata | Without Metadata | Speedup |
|------|--------|-------------|-------------|---------------|------------------|---------|
| production_1 | .tlb | 6.49MB | 4.19MB | 30.3ms | 21.9ms | 1.38x |
| production_2 | .tlb | 77.27MB | 96.95MB | 522.1ms | 122.8ms | 4.25x |
| premiere_example | .tlb | 25.7KB | 35.8KB | 5.5ms | 5.4ms | 1.02x |
| screening_example | .tlb | 7.1KB | 7.3KB | 5.5ms | 5.9ms | 0.93x |

