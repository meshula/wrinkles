# Performance Measurements

- **Generated:** 2026-12-05 20:30:03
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
| production_1 | .otio | 18.20MB | 335.8ms |
| production_2 | .otio | 178.44MB | 2.32s |
| premiere_example | .otio | 112.0KB | 130.2ms |
| screening_example | .otio | 19.5KB | 130.6ms |

## Read Performance

Time to read and convert to TLA format (median of 5 runs).
"vs OTIO v1" is the speedup of the with-metadata read relative to
the python otiocat baseline above (higher is faster).

| File | Format | Size | With Metadata | Without Metadata | Speedup | vs OTIO v1 |
|------|--------|------|---------------|------------------|---------|------------|
| production_1 | .tla | 6.49MB | 30.5ms | 21.2ms | 1.44x | 11.02x |
| production_1 | .tlb | 4.19MB | 27.9ms | 19.0ms | 1.47x | 12.02x |
| production_2 | .tla | 77.27MB | 398.4ms | 110.5ms | 3.60x | 5.83x |
| production_2 | .tlb | 96.95MB | 312.3ms | 53.6ms | 5.82x | 7.43x |
| premiere_example | .tla | 25.7KB | 5.2ms | 4.9ms | 1.07x | 24.89x |
| premiere_example | .tlb | 35.8KB | 4.9ms | 4.9ms | 1.01x | 26.51x |
| screening_example | .tla | 7.1KB | 4.7ms | 4.7ms | 0.99x | 27.92x |
| screening_example | .tlb | 7.3KB | 4.8ms | 4.7ms | 1.01x | 27.33x |

## Write Performance

Time to write from TLA source (median of 5 runs).
"Target Size" is the size of the existing (with-metadata) target
file next to the source, if there is one.

| File | Target | Source Size | Target Size | With Metadata | Without Metadata | Speedup |
|------|--------|-------------|-------------|---------------|------------------|---------|
| production_1 | .tlb | 6.49MB | 4.19MB | 29.6ms | 21.5ms | 1.38x |
| production_2 | .tlb | 77.27MB | 96.95MB | 476.1ms | 121.1ms | 3.93x |
| premiere_example | .tlb | 25.7KB | 35.8KB | 5.3ms | 4.8ms | 1.10x |
| screening_example | .tlb | 7.1KB | 7.3KB | 5.0ms | 4.9ms | 1.03x |

