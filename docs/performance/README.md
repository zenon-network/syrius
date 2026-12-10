# Syrius Performance & Codebase Baseline Scorecard

## Run & Environment Metadata

- **Baseline**: `perf/syrius-speedup-and-trim@85db32e07` (`85db32e07c1e380a29228b15a72cc6c086bb5414`) · 2026-12-10T01:07:50Z · macOS 26.5.1 (25F80) arm64 · Apple M5 Max, 18 cores, 48 GiB RAM · Flutter `3.47.6` / Dart `3.13.5`

## Performance Delta Table

| Metric | Baseline | Goal (-50%) |
| --- | ---: | ---: |
| Cold Start: `main_start` → `access_ready` (median) | 2,578.8 ms | Target <= 1,289.4 ms |
| Cold Start: `main_start` → `access_ready` (p95) | 2,595.0 ms | Target <= 1,297.5 ms |
| Cold Start: `main_start` → `first_frame` (median) | 48.7 ms | Target <= 24.3 ms |
| Cold Start: `splash_lottie_load` span (median) | 644.2 ms | Target <= 322.1 ms |
| Cold Start: `splash_init_app` span (median) | 6.0 ms | Target <= 3.0 ms |
| Cold Start: Outer Wall-Clock (median) | 2,739.7 ms | Target <= 1,369.9 ms |
| Cold Start: Peak RSS (median) | 201.7 MiB | Track (no reg.) |
| RPC S1 (N=5, 20ms RTT): Immediate Unlock Wall-Clock (median) | 160.0 ms | Target <= 80.0 ms |
| RPC S1 (N=5): Total RPC Calls (incl. 5s sweep) | 31 | Target <= 16 |
| RPC S1 (N=5): Duplicate RPC Calls (incl. 5s sweep) | 5 | Target <= 2 |
| RPC S1 (N=10): Total RPC Calls (incl. 5s sweep) | 51 | Target <= 26 |
| RPC S2: Address Switch & Tab Round-Trip Total RPCs | 34 | Target <= 17 |
| RPC S2: Address Switch & Tab Round-Trip Wall-Clock (median) | 2,170.0 ms | Target <= 1,085.0 ms |
| RPC S3: Idle Unlocked Background RPC Rate | 8.0 /min | Target <= 4.0 /min |
| RPC S3: Locked Background RPC Rate | 6.0 /min | Target <= 3.0 /min |
| RPC S3: Idle HTLC SQLCipher Queries/min (Unlocked, 0 swaps) | 24.0 /min | Target <= 12.0 /min |
| UI Micro: Pointer-Burst (500 moves) CPU (median) | 68.91 ms | Target <= 34.45 ms |
| UI Micro: Pointer-Burst `LockBloc` Events | 541 | Target <= 270 |
| UI Micro: Pointer-Burst Timer Recreations | 541 | Target <= 270 |
| UI Micro: Dashboard 200-Row Scroll CPU (median) | 125.68 ms | Target <= 62.84 ms |
| UI Profile (`--profile`): Idle Dashboard Frame Build p95 | 0.22 ms | Target <= 0.11 ms |
| UI Profile (`--profile`): Pointer-Burst Frame Build p95 | 0.34 ms | Target <= 0.17 ms |
| UI Profile (`--profile`): Dashboard Scroll Frame Build p95 | 3.57 ms | Target <= 1.78 ms |
| I/O Logger: 1,000 Redacted Log Lines (median) | 459.5 ms | Target <= 229.7 ms |
| I/O Logger: Throughput (lines/sec) | 2,176 lines/s | Target >= 4,353 lines/s |
| Assets Lottie: `ic_anim_splash.json` Decode (median) | 20.6 ms | Target <= 10.3 ms |
| Assets Lottie: `ic_anim_welcome.json` Decode (median) | 88.4 ms | Target <= 44.2 ms |

## Codebase Trimming Table

| Metric | Baseline |
| --- | ---: |
| Hand-written Dart LOC (`lib/`) | 154,348 |
| Hand-written Dart files (`lib/`) | 893 |
| Hand-written Dart LOC (`test/`) | 121,402 |
| Hand-written Dart LOC (`integration_test/`) | 4,995 |
| Hand-written Dart LOC (`tool/`) | 3,551 |
| Generated Dart LOC (`lib/`) | 17,097 |
| Generated Dart files (`lib/`) | 31 |
| Feature folders (`lib/rearchitecture/features/`) | 115 |
| Direct `dependencies` (`pubspec.yaml`) | 69 |
| Direct `dev_dependencies` (`pubspec.yaml`) | 12 |
| Total packages (`pubspec.lock`) | 284 |
| Transitive packages (`pubspec.lock`) | 203 |
| `assets/` total size (MB) | 47.90 MB |
| `assets/` file count | 27 |
| `assets/lottie/` total size (MB) | 47.69 MB |
| macOS `.app` total bundle size (MiB) | 157.80 MiB |
| macOS `flutter_assets` size (MiB) | 47.40 MiB |
| macOS `flutter_vector_icons` fonts (MiB) | 1.53 MiB |

## Detailed Breakdowns

### Cold-Start Spans & Milestones Breakdown

_Config: macOS `--release`, `exit_after=access_ready`, 7/7 measured runs succeeded (+1 discarded warmup)._

#### Process Wall-Clock & Memory

| Metric | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| Outer wall-clock (`ms`) | 2,739.7 ms | 2,762.7 ms | 2,722.4 ms | 2,768.8 ms | 2,743.1 ms |
| Peak RSS (`MiB`) | 201.7 MiB | 202.5 MiB | 201.7 MiB | 202.7 MiB | 201.9 MiB |
| Peak memory footprint (`MiB`) | 1,638.4 MiB | 1,652.8 MiB | 1,638.1 MiB | 1,653.0 MiB | 1,642.4 MiB |

#### Milestones (`t_ms` from `main_start`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_start` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `run_app` | 45.1 ms | 49.9 ms | 43.9 ms | 50.2 ms | 46.1 ms |
| `first_frame` | 48.7 ms | 53.5 ms | 47.6 ms | 53.7 ms | 49.8 ms |
| `splash_done` | 2,565.8 ms | 2,582.5 ms | 2,558.1 ms | 2,587.9 ms | 2,568.4 ms |
| `access_ready` | 2,578.8 ms | 2,595.0 ms | 2,566.8 ms | 2,601.6 ms | 2,580.0 ms |

#### Spans (`dur_ms`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `binding_init` | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms |
| `znn_paths_init` | 0.4 ms | 0.4 ms | 0.3 ms | 0.4 ms | 0.4 ms |
| `purge_legacy_hydrated` | 1.3 ms | 1.4 ms | 1.3 ms | 1.4 ms | 1.4 ms |
| `hive_and_logger_init` | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms |
| `host_window_init` | 29.8 ms | 31.3 ms | 13.1 ms | 31.6 ms | 26.2 ms |
| `wc_create_and_setup_sl` | 0.4 ms | 0.6 ms | 0.4 ms | 0.6 ms | 0.4 ms |
| `notifications_and_tray` | 8.8 ms | 20.0 ms | 8.1 ms | 23.7 ms | 11.2 ms |
| `community_nodes_and_prefs` | 4.4 ms | 12.9 ms | 3.8 ms | 16.5 ms | 6.0 ms |
| `run_app` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `splash_lottie_load` | 644.2 ms | 659.5 ms | 640.1 ms | 665.0 ms | 646.7 ms |
| `init_wallet_path` | 2.5 ms | 3.0 ms | 1.4 ms | 3.0 ms | 2.4 ms |
| `init_set_node` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `init_load_db_nodes` | 1.2 ms | 1.6 ms | 1.1 ms | 1.7 ms | 1.2 ms |
| `init_hive_boxes` | 2.2 ms | 2.7 ms | 1.8 ms | 2.9 ms | 2.2 ms |
| `splash_init_app` | 6.0 ms | 7.3 ms | 4.9 ms | 7.4 ms | 6.1 ms |

#### Derived Intervals (`ms`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_to_run_app` | 45.1 ms | 49.9 ms | 43.9 ms | 50.2 ms | 46.1 ms |
| `main_to_first_frame` | 48.7 ms | 53.5 ms | 47.6 ms | 53.7 ms | 49.8 ms |
| `main_to_splash_done` | 2,565.8 ms | 2,582.5 ms | 2,558.1 ms | 2,587.9 ms | 2,568.4 ms |
| `main_to_access_ready` | 2,578.8 ms | 2,595.0 ms | 2,566.8 ms | 2,601.6 ms | 2,580.0 ms |
| `run_app_to_first_frame` | 3.6 ms | 3.7 ms | 3.5 ms | 3.7 ms | 3.6 ms |
| `first_frame_to_access_ready` | 2,529.5 ms | 2,543.3 ms | 2,519.2 ms | 2,548.6 ms | 2,530.2 ms |

### RPC Scenarios Breakdown (S1 / S2 / S3)

#### S1 — Post-Unlock → Dashboard Populated

| Addresses | Wall Med | Wall p95 | Immediate RPCs | Total RPCs (+5s) | Duplicate RPCs (+5s) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `n1` | 80.0 ms | 80.0 ms | 14 | 15 | 1 |
| `n5` | 160.0 ms | 160.0 ms | 26 | 31 | 5 |
| `n10` | 260.0 ms | 260.0 ms | 41 | 51 | 10 |

#### S2 (Address Switch & Tab Round-Trip) & S3 (Background Idle Poll Budget)

| Metric | Value / Median | p95 |
| --- | ---: | ---: |
| S2: Address Switch RPCs | 9 | 9 |
| S2: Tab Round-Trip RPCs | 25 | 25 |
| S2: Total RPCs | 34 | 34 |
| S2: Duplicate RPCs | 10 | 10 |
| S2: Total Wall-Clock (median) | 2,170.0 ms | 2,170.0 ms |
| S3: Unlocked Idle RPCs/min | 8.0 /min | 8.0 /min |
| S3: Locked Idle RPCs/min | 6.0 /min | 6.0 /min |
| S3: HTLC SQLCipher Queries/min (Unlocked) | 24.0 /min | 24.0 /min |
| S3: HTLC SQLCipher Queries/min (Locked) | 24.0 /min | 24.0 /min |

#### S2 Per-Step RPC Sample

| Step | RPCs |
| --- | ---: |
| `address_switch` | 9 |
| `pillars` | 8 |
| `settings` | 7 |
| `tokens` | 7 |
| `dashboard_return` | 3 |

### Profile UI Frame Timings (`--profile` macOS)

| Scenario | Frames | Build p50 | Build p95 | Build Max | Raster p50 | Raster p95 | Total p95 | Total Max | Dropped (>16.67ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `dashboard_idle_120` | 123 | 0.16 ms | 0.22 ms | 5.50 ms | 1.60 ms | 2.14 ms | 2.64 ms | 7.70 ms | 0 (0.00%) |
| `pointer_burst_500` | 80 | 0.13 ms | 0.34 ms | 0.81 ms | 0.58 ms | 1.73 ms | 2.09 ms | 4.33 ms | 0 (0.00%) |
| `dashboard_scroll_200` | 33 | 0.09 ms | 3.57 ms | 6.49 ms | 0.58 ms | 1.83 ms | 5.54 ms | 9.49 ms | 0 (0.00%) |
| `transfer_typing` | 123 | 0.21 ms | 0.37 ms | 0.62 ms | 0.49 ms | 1.41 ms | 1.82 ms | 16.56 ms | 0 (0.00%) |
| `pillars_scroll_sort` | 348 | 0.31 ms | 0.87 ms | 6.96 ms | 0.90 ms | 1.70 ms | 2.70 ms | 10.35 ms | 0 (0.00%) |
| `tokens_scroll_search` | 113 | 0.21 ms | 1.04 ms | 14.39 ms | 0.64 ms | 1.50 ms | 3.98 ms | 18.51 ms | 0 (0.00%) |
| `settings_open` | 50 | 0.12 ms | 3.66 ms | 46.24 ms | 0.49 ms | 1.35 ms | 12.46 ms | 62.64 ms | 1 (2.00%) |

### UI Micro-Benchmarks Breakdown

#### Pointer-Burst (500 hover/move + 20 scroll + 20 key events)

| Metric | Value / Median | p95 |
| --- | ---: | ---: |
| `LockBloc` events | 541 | 541 |
| `LockBloc` emissions | 541 | 541 |
| Auto-lock timer recreations | 541 | 541 |
| Burst CPU (median) | 68.91 ms | 131.93 ms |

#### Widget Rebuilds & List Build

| Scenario | CPU Med | CPU p95 | Widget Rebuilds |
| --- | ---: | ---: | ---: |
| `dashboard_scroll_200` | 125.68 ms | 171.97 ms | 3,782 |
| `transfer_typing_48` | 1,155.87 ms | 1,311.87 ms | 34,622 |
| `pillars_scroll_search_sort_150` | 215.13 ms | 311.34 ms | 23,346 |
| `tokens_scroll_search_200` | 154.03 ms | 198.93 ms | 5,314 |
| `settings_open` | 197.06 ms | 285.68 ms | 10,850 |

### Logger & Lottie Decode Micro-Benchmarks

#### Logger Micro-Benchmark (1,000 Redacted Log Lines)

| Metric | Value |
| --- | ---: |
| 1,000 log lines elapsed (median) | 459.5 ms |
| 1,000 log lines elapsed (p95) | 485.7 ms |
| Throughput (lines/sec) | 2,176 lines/s |
| Total bytes written | 146,600 |

#### Lottie Asset Decode Micro-Benchmark

| Asset | Size (MB) | JSON Decode Med | Lottie Parse Med | Total Med | Total p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `ic_anim_splash.json` | 9.99 MB | 11.7 ms | 19.4 ms | 20.6 ms | 23.9 ms |
| `ic_anim_welcome.json` | 17.86 MB | 34.2 ms | 82.2 ms | 88.4 ms | 91.7 ms |
| `ic_anim_map.json` | 9.78 MB | 27.8 ms | 51.1 ms | 52.4 ms | 55.1 ms |
| `ic_anim_pillar.json` | 2.38 MB | 2.7 ms | 4.3 ms | 4.6 ms | 6.0 ms |
| `ic_anim_sentinel.json` | 3.94 MB | 4.0 ms | 7.9 ms | 8.4 ms | 10.6 ms |
| `ic_anim_zts.json` | 3.47 MB | 3.8 ms | 6.3 ms | 7.0 ms | 9.4 ms |

### Lottie Assets Size Breakdown

| Lottie Asset | Bytes | MB (SI) | MiB (Binary) |
| --- | ---: | ---: | ---: |
| `ic_anim_welcome.json` | 17,861,056 | 17.861 MB | 17.034 MiB |
| `ic_anim_splash.json` | 9,987,754 | 9.988 MB | 9.525 MiB |
| `ic_anim_map.json` | 9,775,698 | 9.776 MB | 9.323 MiB |
| `ic_anim_sentinel.json` | 3,935,342 | 3.935 MB | 3.753 MiB |
| `ic_anim_zts.json` | 3,473,534 | 3.474 MB | 3.313 MiB |
| `ic_anim_pillar.json` | 2,380,765 | 2.381 MB | 2.270 MiB |
| `ic_anim_eye.json` | 261,790 | 0.262 MB | 0.250 MiB |
| `ic_anim_no_data.json` | 11,072 | 0.011 MB | 0.011 MiB |
| `ic_anim_plasma_generation.json` | 4,124 | 0.004 MB | 0.004 MiB |

## How to Reproduce

Run the complete benchmark suite on any branch (macOS `--release` cold start + codebase/bundle metrics + RPC + UI micro + logger/Lottie + macOS `--profile` Metal frame timings):

```bash
# Capture a fresh snapshot on the current branch and compare against the committed baseline:
python3 tool/benchmark/run_all.py \
  --out /tmp/syrius_bench_head.json \
  --markdown-out /tmp/syrius_bench_delta.md \
  --baseline docs/performance/baseline.json

# Regenerate the committed baseline JSON and scorecard:
python3 tool/benchmark/run_all.py \
  --out docs/performance/baseline.json \
  --markdown-out docs/performance/README.md
```

Run individual benchmark components:

```bash
# 1. Isolated macOS --release cold-start benchmark (1 warmup + 7 measured runs, peak RSS, bundle size):
python3 tool/benchmark/run_cold_start.py --mode release --runs 7 --warmup 1 --exit-after access_ready --verbose

# 2. Codebase, dependency, asset, and macOS .app bundle metrics:
python3 tool/benchmark/codebase_metrics.py --auto-app-path

# 3. Deterministic RPC benchmarks (S1 post-unlock, S2 address switch & tab round-trip, S3 idle poll budget):
flutter test -r expanded tool/benchmark/rpc_benchmark_test.dart

# 4. UI micro-benchmarks (pointer burst LockBloc/timer churn + 5 widget rebuild scenarios):
flutter test -r expanded tool/benchmark/ui_micro_benchmark_test.dart

# 5. Logger & Lottie asset decode micro-benchmarks:
flutter test -r expanded tool/benchmark/io_and_assets_benchmark_test.dart

# 6. Real macOS --profile Metal UI frame timings via flutter drive:
flutter drive -d macos --profile \
  --driver=integration_test/benchmarks/driver.dart \
  --target=integration_test/benchmarks/ui_frame_timing_benchmark_test.dart

# 7. Render a 2-way or 3-way Markdown delta report from saved JSON snapshots:
python3 tool/benchmark/compare_baseline.py \
  --baseline docs/performance/baseline.json \
  --base /tmp/syrius_bench_base.json \
  --head /tmp/syrius_bench_head.json \
  --out /tmp/syrius_bench_delta.md
```
