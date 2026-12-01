# Performance Measurements

- **Generated:** 2026-12-01 11:24:32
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
| production_1 | .otio | 18.20MB | 310.1ms |
| production_2 | .otio | 178.44MB | 2.27s |
| premiere_example | .otio | 112.0KB | 127.5ms |
| screening_example | .otio | 19.5KB | 126.8ms |

## Read Performance

Time to read and convert to TLA format (median of 5 runs).
"vs OTIO v1" is the speedup of the with-metadata read relative to
the python otiocat baseline above (higher is faster).

| File | Format | Size | With Metadata | Without Metadata | Speedup | vs OTIO v1 |
|------|--------|------|---------------|------------------|---------|------------|
| production_1 | .tla | 6.49MB | 29.6ms | 20.2ms | 1.46x | 10.47x |
| production_1 | .tlb | 4.19MB | 29.1ms | 18.3ms | 1.59x | 10.64x |
| production_2 | .tla | 77.27MB | 454.0ms | 110.2ms | 4.12x | 5.00x |
| production_2 | .tlb | 96.95MB | 393.7ms | 54.9ms | 7.17x | 5.77x |
| premiere_example | .tla | 25.7KB | 6.4ms | 5.3ms | 1.22x | 19.84x |
| premiere_example | .tlb | 35.8KB | 5.1ms | 5.4ms | 0.95x | 24.91x |
| screening_example | .tla | 7.1KB | 5.3ms | 4.9ms | 1.08x | 23.80x |
| screening_example | .tlb | 7.3KB | 5.5ms | 5.1ms | 1.09x | 23.05x |

## Write Performance

Time to write from TLA source (median of 5 runs).
"Target Size" is the size of the existing (with-metadata) target
file next to the source, if there is one.

| File | Target | Source Size | Target Size | With Metadata | Without Metadata | Speedup |
|------|--------|-------------|-------------|---------------|------------------|---------|
| production_1 | .tlb | 6.49MB | 4.19MB | 29.2ms | 20.9ms | 1.40x |
| production_2 | .tlb | 77.27MB | 96.95MB | 494.1ms | 118.2ms | 4.18x |
| premiere_example | .tlb | 25.7KB | 35.8KB | 5.9ms | 5.7ms | 1.03x |
| screening_example | .tlb | 7.1KB | 7.3KB | 5.6ms | 5.8ms | 0.95x |

