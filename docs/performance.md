# Performance Measurements

- **Generated:** 2026-12-14 11:10:12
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
| production_1 | .tlb | 924.9KB | 671.5KB | 253.4KB |
| production_2 | .otio | 178.44MB | - | - |
| production_2 | .tla | 77.27MB | - | - |
| production_2 | .tlb | 40.44MB | 3.21MB | 37.22MB |
| premiere_example | .otio | 112.0KB | - | - |
| premiere_example | .tla | 25.7KB | - | - |
| premiere_example | .tlb | 7.9KB | 1.4KB | 6.4KB |
| screening_example | .otio | 19.5KB | - | - |
| screening_example | .tla | 7.1KB | - | - |
| screening_example | .tlb | 1.7KB | 762B | 947B |

## Baseline Read Performance (OTIO v1, python)

Time for `otiocat <file>.otio > /dev/null` (median of 5 runs).

| File | Format | Size | Read Time |
|------|--------|------|-----------|
| production_1 | .otio | 18.20MB | 325.6ms |
| production_2 | .otio | 178.44MB | 2.31s |
| premiere_example | .otio | 112.0KB | 128.0ms |
| screening_example | .otio | 19.5KB | 127.8ms |

## Read Performance

Time to read and convert to TLA format (median of 5 runs).
"vs OTIO v1" is the speedup of the with-metadata read relative to
the python otiocat baseline above (higher is faster).

| File | Format | Size | With Metadata | Without Metadata | Speedup | vs OTIO v1 |
|------|--------|------|---------------|------------------|---------|------------|
| production_1 | .tla | 6.49MB | 30.5ms | 21.1ms | 1.44x | 10.68x |
| production_1 | .tlb | 924.9KB | 22.6ms | 15.0ms | 1.51x | 14.39x |
| production_2 | .tla | 77.27MB | 379.7ms | 111.9ms | 3.39x | 6.10x |
| production_2 | .tlb | 40.44MB | 262.1ms | 37.8ms | 6.94x | 8.83x |
| premiere_example | .tla | 25.7KB | 5.2ms | 5.6ms | 0.94x | 24.39x |
| premiere_example | .tlb | 7.9KB | 5.9ms | 4.9ms | 1.21x | 21.86x |
| screening_example | .tla | 7.1KB | 5.0ms | 5.4ms | 0.93x | 25.40x |
| screening_example | .tlb | 1.7KB | 5.5ms | 4.8ms | 1.14x | 23.37x |

## Write Performance

Time to write from TLA source (median of 5 runs).
"Target Size" is the size of the existing (with-metadata) target
file next to the source, if there is one.

| File | Target | Source Size | Target Size | With Metadata | Without Metadata | Speedup |
|------|--------|-------------|-------------|---------------|------------------|---------|
| production_1 | .tlb | 6.49MB | 924.9KB | 23.3ms | 17.1ms | 1.36x |
| production_2 | .tlb | 77.27MB | 40.44MB | 272.6ms | 100.5ms | 2.71x |
| premiere_example | .tlb | 25.7KB | 7.9KB | 5.8ms | 5.9ms | 0.99x |
| screening_example | .tlb | 7.1KB | 1.7KB | 4.9ms | 4.8ms | 1.03x |

