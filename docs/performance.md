# Performance Measurements

- **Generated:** 2026-12-14 12:13:01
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
| production_1 | .tlb | 831.9KB | 578.5KB | 253.4KB |
| production_2 | .otio | 178.44MB | - | - |
| production_2 | .tla | 77.27MB | - | - |
| production_2 | .tlb | 40.26MB | 3.04MB | 37.22MB |
| premiere_example | .otio | 112.0KB | - | - |
| premiere_example | .tla | 25.7KB | - | - |
| premiere_example | .tlb | 7.7KB | 1.3KB | 6.4KB |
| screening_example | .otio | 19.5KB | - | - |
| screening_example | .tla | 7.1KB | - | - |
| screening_example | .tlb | 1.6KB | 674B | 947B |

## Baseline Read Performance (OTIO v1, python)

Time for `otiocat <file>.otio > /dev/null` (median of 5 runs).

| File | Format | Size | Read Time |
|------|--------|------|-----------|
| production_1 | .otio | 18.20MB | 311.5ms |
| production_2 | .otio | 178.44MB | 2.21s |
| premiere_example | .otio | 112.0KB | 127.0ms |
| screening_example | .otio | 19.5KB | 126.9ms |

## Read Performance

Time to read and convert to TLA format (median of 5 runs).
"vs OTIO v1" is the speedup of the with-metadata read relative to
the python otiocat baseline above (higher is faster).

| File | Format | Size | With Metadata | Without Metadata | Speedup | vs OTIO v1 |
|------|--------|------|---------------|------------------|---------|------------|
| production_1 | .tla | 6.49MB | 29.2ms | 20.3ms | 1.44x | 10.68x |
| production_1 | .tlb | 831.9KB | 22.5ms | 14.0ms | 1.60x | 13.83x |
| production_2 | .tla | 77.27MB | 361.7ms | 106.5ms | 3.40x | 6.11x |
| production_2 | .tlb | 40.26MB | 244.2ms | 34.6ms | 7.06x | 9.05x |
| premiere_example | .tla | 25.7KB | 5.2ms | 4.9ms | 1.05x | 24.56x |
| premiere_example | .tlb | 7.7KB | 4.9ms | 4.8ms | 1.02x | 25.66x |
| screening_example | .tla | 7.1KB | 4.8ms | 4.8ms | 1.01x | 26.19x |
| screening_example | .tlb | 1.6KB | 4.8ms | 4.8ms | 1.00x | 26.45x |

## Write Performance

Time to write from TLA source (median of 5 runs).
"Target Size" is the size of the existing (with-metadata) target
file next to the source, if there is one.

| File | Target | Source Size | Target Size | With Metadata | Without Metadata | Speedup |
|------|--------|-------------|-------------|---------------|------------------|---------|
| production_1 | .tlb | 6.49MB | 831.9KB | 23.2ms | 16.7ms | 1.39x |
| production_2 | .tlb | 77.27MB | 40.26MB | 255.2ms | 95.4ms | 2.68x |
| premiere_example | .tlb | 25.7KB | 7.7KB | 6.8ms | 5.0ms | 1.36x |
| screening_example | .tlb | 7.1KB | 1.6KB | 4.9ms | 4.9ms | 1.00x |

