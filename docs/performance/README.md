# Syrius Performance & Codebase Baseline Scorecard

## Run & Environment Metadata

- **Baseline**: `perf/syrius-speedup-and-trim@40a5b4006` (`40a5b4006a09e6cf97d2deebdb035929b92a792e`) · 2026-12-10T01:53:55Z · macOS 26.5.1 (25F80) arm64 · Apple M5 Max, 18 cores, 48 GiB RAM · Flutter `3.47.6` / Dart `3.13.5`

## Performance Delta Table

| Metric | Baseline | Goal (-50%) |
| --- | ---: | ---: |
| Cold Start (First-Run): Net `main_start` → `access_ready` excl. intro wait (median) | 707.5 ms | Target <= 353.8 ms |
| Cold Start (First-Run): Net `main_start` → `access_ready` excl. intro wait (p95) | 709.0 ms | Target <= 354.5 ms |
| Cold Start (First-Run): Gross `main_start` → `access_ready` incl. intro wait (median) | 2,576.1 ms | Track (no reg.) |
| Cold Start (First-Run): `main_start` → `first_frame` (median) | 48.3 ms | Target <= 24.2 ms |
| Cold Start (First-Run): `splash_lottie_load` span (median) | 643.4 ms | Target <= 321.7 ms |
| Cold Start (First-Run): `splash_init_app` span (median) | 7.0 ms | Target <= 3.5 ms |
| Cold Start (First-Run): Outer Wall-Clock incl. intro wait (median) | 2,728.7 ms | Track (no reg.) |
| Cold Start (First-Run): Peak RSS (median) | 201.6 MiB | Track (no reg.) |
| Cold Start (First-Run): Peak Memory Footprint (median) | 1,638.6 MiB | Target <= 819.3 MiB |
| Cold Start (Returning-User): Net `main_start` → `lock_ready` excl. intro wait (median) | 727.1 ms | Target <= 363.5 ms |
| Cold Start (Returning-User): Gross `main_start` → `lock_ready` incl. intro wait (median) | 2,595.7 ms | Track (no reg.) |
| Cold Start (Returning-User): Peak Memory Footprint (median) | 1,638.9 MiB | Track (no reg.) |
| RPC S1 (N=5): Immediate Unlock Simulated latency @ 20 ms/RPC (median) | 160.0 ms | Target <= 80.0 ms |
| RPC S1 (N=5): Total RPC Calls (incl. 5s sweep) | 31 | Target <= 15 |
| RPC S1 (N=5): Duplicate RPC Calls (incl. 5s sweep) | 5 | Target <= 2 |
| RPC S1 (N=10): Total RPC Calls (incl. 5s sweep) | 51 | Target <= 25 |
| RPC S2: Address Switch & Tab Round-Trip Total RPCs | 34 | Target <= 17 |
| RPC S2: Address Switch & Tab Round-Trip Duplicate RPCs | 10 | Target <= 5 |
| RPC S2: Address Switch & Tab Round-Trip Simulated latency @ 20 ms/RPC (median) | 240.0 ms | Track (no reg.) |
| RPC S3: Idle Unlocked Background RPC Rate | 8.0 /min | Target <= 4.0 /min |
| RPC S3: Locked Background RPC Rate | 6.0 /min | Target <= 3.0 /min |
| RPC S3: Idle HTLC Sync Repo Reads/min (Unlocked, 0 swaps) | 24.0 /min | Target <= 12.0 /min |
| UI Micro: Pointer-Burst (500 moves) CPU (median) | 70.31 ms | Target <= 35.16 ms |
| UI Micro: Pointer-Burst `LockBloc` Events | 541 | Target <= 270 |
| UI Micro: Pointer-Burst Timer Recreations | 541 | Target <= 270 |
| UI Micro: Dashboard 200-Row Scroll CPU (median) | 121.27 ms | Target <= 60.63 ms |
| UI Profile (`--profile`): Idle Dashboard Frames (2s, test binding) | 106 | Track (no reg.) |
| UI Profile (`--profile`): Idle Dashboard Frame Build p95 | 0.22 ms | Track (no reg.) |
| UI Profile (`--profile`): Pointer-Burst Frame Build p95 | 0.57 ms | Track (no reg.) |
| UI Profile (`--profile`): Dashboard Scroll Frame Build p95 | 3.87 ms | Track (no reg.) |
| I/O Logger: 1,000 Redacted Log Lines (median) | 464.2 ms | Target <= 232.1 ms |
| I/O Logger: Throughput (lines/sec) | 2,154 lines/s | Target >= 4,309 lines/s |
| Assets Lottie: `ic_anim_splash.json` Full `AssetLottie.load` (median) | 603.8 ms | Target <= 301.9 ms |
| Assets Lottie: `ic_anim_welcome.json` Full `AssetLottie.load` (median) | 103.5 ms | Target <= 51.7 ms |

## Codebase Trimming Table

| Metric | Baseline |
| --- | ---: |
| Hand-written Dart LOC (`lib/`) | 154,395 |
| Hand-written Dart files (`lib/`) | 894 |
| Hand-written Dart LOC (`test/`) | 121,452 |
| Hand-written Dart LOC (`integration_test/`) | 5,011 |
| Hand-written Dart LOC (`tool/`) | 3,675 |
| Hand-written Dart LOC (`tool/`, excl. `tool/benchmark/`) | 119 |
| Generated Dart LOC (`lib/`) | 17,097 |
| Generated Dart files (`lib/`) | 31 |
| Feature folders (`lib/rearchitecture/features/`) | 115 |
| Direct `dependencies` (`pubspec.yaml`) | 69 |
| Direct `dev_dependencies` (`pubspec.yaml`) | 12 |
| Total packages (`pubspec.lock`) | 284 |
| Transitive packages (`pubspec.lock`) | 203 |
| `assets/` total size (MiB) | 45.68 MiB |
| `assets/` file count | 27 |
| `assets/lottie/` total size (MiB) | 45.48 MiB |
| macOS `.app` total bundle size (MiB) | 157.82 MiB |
| macOS `flutter_assets` size (MiB) | 47.40 MiB |
| macOS `flutter_vector_icons` fonts (MiB) | 1.53 MiB |

_Pre-Stage-1 `develop@6f8a7d227` reference (before adding opt-in perf tracing and `tool/benchmark/`): `153,809` hand-written LOC across `892` files in `lib/`, `17,097` generated LOC across `31` files in `lib/`, and `119` hand-written LOC in `tool/`._

## Detailed Breakdowns

### Cold-Start Spans & Milestones Breakdown (First-Run)

_Config: macOS `--release`, `exit_after=access_ready`, 7/7 measured runs succeeded (+1 discarded warmup)._

#### Process Wall-Clock & Memory

| Metric | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| Outer wall-clock incl. intro wait (`ms`) | 2,728.7 ms | 2,735.9 ms | 2,717.3 ms | 2,735.9 ms | 2,728.4 ms |
| Net cold start excl. intro wait (`ms`) | 707.5 ms | 709.0 ms | 695.7 ms | 709.0 ms | 705.6 ms |
| Peak RSS (`MiB`) | 201.6 MiB | 202.6 MiB | 201.4 MiB | 202.8 MiB | 201.9 MiB |
| Peak memory footprint (`MiB`) | 1,638.6 MiB | 1,652.1 MiB | 1,638.2 MiB | 1,656.9 MiB | 1,641.6 MiB |

#### Milestones (`t_ms` from `main_start`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_start` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `run_app` | 44.6 ms | 47.0 ms | 43.1 ms | 47.2 ms | 45.1 ms |
| `first_frame` | 48.3 ms | 50.6 ms | 46.6 ms | 50.8 ms | 48.8 ms |
| `splash_done` | 2,564.3 ms | 2,567.1 ms | 2,559.1 ms | 2,567.2 ms | 2,563.9 ms |
| `access_ready` | 2,576.1 ms | 2,578.1 ms | 2,564.9 ms | 2,578.3 ms | 2,574.6 ms |

#### Spans (`dur_ms`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `binding_init` | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms |
| `znn_paths_init` | 0.4 ms | 0.4 ms | 0.4 ms | 0.4 ms | 0.4 ms |
| `purge_legacy_hydrated` | 1.1 ms | 1.1 ms | 1.0 ms | 1.1 ms | 1.1 ms |
| `hive_and_logger_init` | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms |
| `host_window_init` | 29.7 ms | 31.1 ms | 28.5 ms | 31.3 ms | 29.9 ms |
| `wc_create_and_setup_sl` | 0.4 ms | 0.4 ms | 0.4 ms | 0.4 ms | 0.4 ms |
| `notifications_and_tray` | 8.2 ms | 8.2 ms | 8.1 ms | 8.2 ms | 8.1 ms |
| `community_nodes_and_prefs` | 4.6 ms | 5.6 ms | 3.7 ms | 5.7 ms | 4.7 ms |
| `run_app` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `splash_lottie_load` | 643.4 ms | 645.2 ms | 640.8 ms | 645.8 ms | 643.2 ms |
| `splash_intro_wait` | 1,869.1 ms | 1,869.4 ms | 1,868.3 ms | 1,869.4 ms | 1,868.9 ms |
| `init_wallet_path` | 2.6 ms | 4.2 ms | 0.6 ms | 4.8 ms | 2.3 ms |
| `init_set_node` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `init_load_db_nodes` | 1.1 ms | 1.6 ms | 0.5 ms | 1.7 ms | 1.1 ms |
| `init_hive_boxes` | 1.9 ms | 2.6 ms | 0.9 ms | 2.6 ms | 1.9 ms |
| `splash_init_app` | 7.0 ms | 7.7 ms | 2.3 ms | 7.9 ms | 5.6 ms |

#### Derived Intervals (`ms`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_to_run_app` | 44.6 ms | 47.0 ms | 43.1 ms | 47.2 ms | 45.1 ms |
| `main_to_first_frame` | 48.3 ms | 50.6 ms | 46.6 ms | 50.8 ms | 48.8 ms |
| `main_to_splash_done` | 2,564.3 ms | 2,567.1 ms | 2,559.1 ms | 2,567.2 ms | 2,563.9 ms |
| `main_to_access_ready` | 2,576.1 ms | 2,578.1 ms | 2,564.9 ms | 2,578.3 ms | 2,574.6 ms |
| `run_app_to_first_frame` | 3.6 ms | 3.7 ms | 3.5 ms | 3.7 ms | 3.6 ms |
| `first_frame_to_access_ready` | 2,526.3 ms | 2,531.0 ms | 2,516.7 ms | 2,531.7 ms | 2,525.8 ms |
| `net_main_to_access_ready` | 707.5 ms | 709.0 ms | 695.7 ms | 709.0 ms | 705.6 ms |
| `net_cold_start_ms` | 707.5 ms | 709.0 ms | 695.7 ms | 709.0 ms | 705.6 ms |

### Cold-Start Spans & Milestones Breakdown (Returning-User `lock_ready`)

_Config: macOS `--release`, `exit_after=lock_ready`, synthetic dummy keystore seeded per run, 7/7 measured runs succeeded (+1 discarded warmup)._

#### Process Wall-Clock & Memory

| Metric | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| Outer wall-clock incl. intro wait (`ms`) | 2,752.4 ms | 2,783.9 ms | 2,725.0 ms | 2,796.7 ms | 2,752.1 ms |
| Net cold start excl. intro wait (`ms`) | 727.1 ms | 757.7 ms | 711.7 ms | 770.3 ms | 728.6 ms |
| Peak RSS (`MiB`) | 202.2 MiB | 204.1 MiB | 201.5 MiB | 204.1 MiB | 202.6 MiB |
| Peak memory footprint (`MiB`) | 1,638.9 MiB | 1,652.3 MiB | 1,638.5 MiB | 1,652.4 MiB | 1,642.8 MiB |

#### Milestones (`t_ms` from `main_start`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_start` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `run_app` | 44.1 ms | 48.5 ms | 42.3 ms | 49.8 ms | 44.6 ms |
| `first_frame` | 47.8 ms | 52.3 ms | 46.0 ms | 53.5 ms | 48.3 ms |
| `splash_done` | 2,567.1 ms | 2,602.9 ms | 2,559.6 ms | 2,617.1 ms | 2,573.2 ms |
| `lock_ready` | 2,595.7 ms | 2,627.0 ms | 2,580.6 ms | 2,639.5 ms | 2,597.7 ms |

#### Spans (`dur_ms`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `binding_init` | 0.1 ms | 0.2 ms | 0.1 ms | 0.2 ms | 0.1 ms |
| `znn_paths_init` | 0.2 ms | 0.2 ms | 0.1 ms | 0.2 ms | 0.2 ms |
| `purge_legacy_hydrated` | 1.1 ms | 1.2 ms | 1.0 ms | 1.2 ms | 1.1 ms |
| `hive_and_logger_init` | 0.2 ms | 0.2 ms | 0.2 ms | 0.2 ms | 0.2 ms |
| `host_window_init` | 25.4 ms | 30.5 ms | 0.4 ms | 31.2 ms | 23.1 ms |
| `wc_create_and_setup_sl` | 0.4 ms | 0.5 ms | 0.4 ms | 0.5 ms | 0.4 ms |
| `notifications_and_tray` | 11.2 ms | 23.5 ms | 8.4 ms | 28.5 ms | 13.2 ms |
| `community_nodes_and_prefs` | 4.6 ms | 11.5 ms | 4.4 ms | 14.0 ms | 6.1 ms |
| `run_app` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms |
| `splash_lottie_load` | 644.6 ms | 680.1 ms | 642.0 ms | 692.8 ms | 651.9 ms |
| `splash_intro_wait` | 1,869.1 ms | 1,869.5 ms | 1,868.6 ms | 1,869.5 ms | 1,869.0 ms |
| `init_wallet_path` | 1.8 ms | 2.5 ms | 0.9 ms | 2.5 ms | 1.8 ms |
| `init_set_node` | 0.1 ms | 0.1 ms | 0.0 ms | 0.1 ms | 0.1 ms |
| `init_load_db_nodes` | 1.3 ms | 1.7 ms | 0.8 ms | 1.8 ms | 1.3 ms |
| `init_hive_boxes` | 2.2 ms | 6.2 ms | 1.6 ms | 6.8 ms | 3.2 ms |
| `splash_init_app` | 6.2 ms | 10.3 ms | 3.5 ms | 11.1 ms | 6.7 ms |

#### Derived Intervals (`ms`)

| Name | Median | p95 | Min | Max | Mean |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_to_run_app` | 44.1 ms | 48.5 ms | 42.3 ms | 49.8 ms | 44.6 ms |
| `main_to_first_frame` | 47.8 ms | 52.3 ms | 46.0 ms | 53.5 ms | 48.3 ms |
| `main_to_splash_done` | 2,567.1 ms | 2,602.9 ms | 2,559.6 ms | 2,617.1 ms | 2,573.2 ms |
| `main_to_lock_ready` | 2,595.7 ms | 2,627.0 ms | 2,580.6 ms | 2,639.5 ms | 2,597.7 ms |
| `run_app_to_first_frame` | 3.7 ms | 3.8 ms | 3.6 ms | 3.8 ms | 3.7 ms |
| `first_frame_to_lock_ready` | 2,542.5 ms | 2,578.3 ms | 2,534.1 ms | 2,590.2 ms | 2,549.4 ms |
| `net_main_to_lock_ready` | 727.1 ms | 757.7 ms | 711.7 ms | 770.3 ms | 728.6 ms |
| `net_cold_start_ms` | 727.1 ms | 757.7 ms | 711.7 ms | 770.3 ms | 728.6 ms |

### RPC Scenarios Breakdown (S1 / S2 / S3)

#### S1 — Post-Unlock → Dashboard Populated (Simulated @ 20 ms/RPC)

| Addresses | Sim Lat Med | Sim Lat p95 | Immediate RPCs | Total RPCs (+5s) | Duplicate RPCs (+5s) |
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
| S2: Total Simulated latency @ 20 ms/RPC (median) | 240.0 ms | 240.0 ms |
| S3: Unlocked Idle RPCs/min | 8.0 /min | 8.0 /min |
| S3: Locked Idle RPCs/min | 6.0 /min | 6.0 /min |
| S3: HTLC Sync Repo Reads/min (Unlocked) | 24.0 /min | 24.0 /min |
| S3: HTLC Sync Repo Reads/min (Locked) | 24.0 /min | 24.0 /min |

#### S2 Per-Step RPC Sample

| Step | RPCs | Simulated Latency @ 20 ms/RPC |
| --- | ---: | ---: |
| `address_switch` | 9 | 40.0 ms |
| `pillars` | 8 | 60.0 ms |
| `settings` | 7 | 60.0 ms |
| `tokens` | 7 | 40.0 ms |
| `dashboard_return` | 3 | 40.0 ms |

### Profile UI Frame Timings (`--profile` macOS)

_Dropped frames use the 60 Hz reference frame budget (`16.67 ms`). `dashboard_idle_2s` observes a 2s real-time window under `IntegrationTestWidgetsFlutterBinding` (`fullyLive`) without manual `tester.pump()` calls; tracked only because production ambient animations are gated off under test bindings and `fullyLive` latches vsync frames after any scheduled frame._

| Scenario | Frames | Build p50 | Build p95 | Build Max | Raster p50 | Raster p95 | Total p95 | Total Max | Dropped (>16.67ms, 60 Hz) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `dashboard_idle_2s` | 106 | 0.15 ms | 0.22 ms | 7.08 ms | 1.25 ms | 1.68 ms | 1.99 ms | 13.67 ms | 0 (0.00%) |
| `pointer_burst_500` | 85 | 0.13 ms | 0.57 ms | 1.91 ms | 0.92 ms | 1.62 ms | 2.29 ms | 6.93 ms | 0 (0.00%) |
| `dashboard_scroll_200` | 33 | 0.09 ms | 3.87 ms | 5.85 ms | 0.53 ms | 1.55 ms | 5.22 ms | 7.87 ms | 0 (0.00%) |
| `transfer_typing` | 122 | 0.20 ms | 0.55 ms | 1.31 ms | 0.59 ms | 1.32 ms | 2.12 ms | 21.76 ms | 0 (0.00%) |
| `pillars_scroll_sort` | 350 | 0.29 ms | 0.80 ms | 6.77 ms | 0.98 ms | 1.57 ms | 2.73 ms | 10.42 ms | 0 (0.00%) |
| `tokens_scroll_search` | 105 | 0.19 ms | 1.71 ms | 14.49 ms | 0.57 ms | 1.33 ms | 5.64 ms | 15.16 ms | 0 (0.00%) |
| `settings_open` | 58 | 0.15 ms | 2.20 ms | 58.85 ms | 0.52 ms | 1.24 ms | 3.20 ms | 70.92 ms | 1 (1.72%) |

### UI Micro-Benchmarks Breakdown

#### Pointer-Burst (500 hover/move + 20 scroll + 20 key events)

| Metric | Value / Median | p95 |
| --- | ---: | ---: |
| `LockBloc` events | 541 | 541 |
| `LockBloc` emissions | 541 | 541 |
| Auto-lock timer recreations | 541 | 541 |
| Burst CPU (median) | 70.31 ms | 98.67 ms |

#### Widget Rebuilds & List Build

| Scenario | CPU Med | CPU p95 | Widget Rebuilds |
| --- | ---: | ---: | ---: |
| `dashboard_scroll_200` | 121.27 ms | 146.71 ms | 3,773 |
| `transfer_typing_48` | 1,181.83 ms | 1,230.75 ms | 34,622 |
| `pillars_scroll_search_sort_150` | 213.89 ms | 267.77 ms | 22,030 |
| `tokens_scroll_search_200` | 152.52 ms | 172.06 ms | 5,314 |
| `settings_open` | 211.86 ms | 225.89 ms | 10,850 |

### Logger & Lottie Decode Micro-Benchmarks

#### Logger Micro-Benchmark (1,000 Redacted Log Lines)

| Metric | Value |
| --- | ---: |
| 1,000 log lines elapsed (median) | 464.2 ms |
| 1,000 log lines elapsed (p95) | 470.8 ms |
| Throughput (lines/sec) | 2,154 lines/s |
| Total bytes written | 149,191 |

#### Lottie Asset Decode Micro-Benchmark (`AssetLottie.load` incl. embedded images)

| Asset | Size (MiB) | Embedded Images | JSON Decode Med | Lottie Parse Med | Full Load Med | Full Load p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `ic_anim_splash.json` | 9.53 MiB | 56 | 10.7 ms | 21.5 ms | 603.8 ms | 611.3 ms |
| `ic_anim_welcome.json` | 17.03 MiB | 0 | 34.7 ms | 87.8 ms | 103.5 ms | 105.2 ms |
| `ic_anim_map.json` | 9.32 MiB | 0 | 25.7 ms | 55.9 ms | 58.9 ms | 62.5 ms |
| `ic_anim_pillar.json` | 2.27 MiB | 83 | 2.7 ms | 5.2 ms | 116.1 ms | 117.4 ms |
| `ic_anim_sentinel.json` | 3.75 MiB | 69 | 5.6 ms | 7.7 ms | 110.8 ms | 115.5 ms |
| `ic_anim_zts.json` | 3.31 MiB | 46 | 3.4 ms | 6.6 ms | 106.0 ms | 109.5 ms |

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

## Methodology & Limitations

- **Debug JIT micro-benchmarks vs. `--release` / `--profile` AOT**: `rpc`, `ui_micro`, and `io_and_assets` run under `flutter test` (Dart VM JIT, headless `TestWidgetsFlutterBinding`, no GPU rasterization). Their timings are intended for deterministic before/after relative deltas; real AOT CPU/memory and Metal GPU frame timings come from `--release` cold-start runs and `--profile` `flutter drive`.
- **Net vs. Gross cold start**: `SplashScreen` holds a fixed `Timer(composition.duration)` (~1,867 ms for `ic_anim_splash.json`). The `-50%` cold-start goal targets **Net Cold Start** (`main_start -> access_ready` / `lock_ready` minus `splash_intro_wait`), while **Gross Cold Start** and **Outer Wall-Clock** remain tracked headline rows.
- **Simulated RPC clock**: RPC scenarios (`S1`, `S2`, `S3`) run against `BenchmarkFakeWsClient` under Flutter's `FakeAsync` clock with synthetic `20 ms/RPC` delay and zero network/TLS/DNS jitter. Latency rows are labeled `Simulated latency @ 20 ms/RPC`; primary S2 goals target RPC and duplicate counts.
- **Warm OS disk / page cache**: Cold-start measurements discard 1 warmup launch and run 7 sequential launches on a live workstation; dyld shared cache and asset pages are warm in OS RAM (measuring warm-cache process cold start rather than post-reboot cold disk reads).
- **macOS isolation limits (`HOME` + `CFFIXED_USER_HOME`)**: Each cold-start run sets both `HOME` and `CFFIXED_USER_HOME` to a fresh `tempfile.mkdtemp` directory (isolating `~/Library/znn`, `NSHomeDirectory()`, and Application Support). macOS Keychain items, `NSUserDefaults` (`cfprefsd`), and host `TMPDIR` are not sandboxed per run.
- **Returning-user unlock boundary**: The returning-user cold-start suite (`--exit-after lock_ready`) generates a synthetic non-secret dummy keystore and Hive preferences at benchmark time inside each isolated temp `HOME` to measure startup through `LockTabChild` wallet discovery and first paint. Interactive Argon2id password entry and live node unlock are not automated in the cold-start binary runner (post-unlock RPC fan-out is measured in `rpc_benchmark_test.dart` S1).
- **Frame budget & binary units**: `--profile` dropped-frame counts use the **60 Hz reference frame budget (`16.67 ms`)** (120 Hz ProMotion displays have an `8.33 ms` refresh interval). Memory, `.app` bundle, and asset tables use binary **MiB** (`1,048,576` bytes); SI **MB** (`1,000,000` bytes) is explicitly labeled `MB (SI)` where shown.
- **Test-binding ambient animation gating**: Production ambient animations (`SyriusHeroBanner`, `_PulsingStatusDot`, `_HiddenBalanceEye`, plasma animations) are gated on `WidgetsBinding.instance is WidgetsFlutterBinding`, so `flutter test` and `IntegrationTestWidgetsFlutterBinding` (`flutter drive`) run with ambient animations disabled, and `fullyLive` latches vsync frames after any scheduled frame. `dashboard_idle_2s` is therefore tracked for regression awareness rather than as a `-50%` goal row.

## How to Reproduce

Run the complete benchmark suite on any branch (macOS `--release` first-run + returning-user cold start, codebase/bundle metrics, RPC, UI micro, logger/Lottie, and macOS `--profile` Metal frame timings):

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
# 1a. Isolated macOS --release first-run cold-start benchmark (1 warmup + 7 measured runs):
python3 tool/benchmark/run_cold_start.py --mode release --runs 7 --warmup 1 --exit-after access_ready --verbose

# 1b. Isolated macOS --release returning-user cold-start benchmark (synthetic dummy keystore -> lock_ready):
python3 tool/benchmark/run_cold_start.py --mode release --runs 7 --warmup 1 --exit-after lock_ready --returning-user --verbose

# 2. Codebase, dependency, asset, and macOS .app bundle metrics:
python3 tool/benchmark/codebase_metrics.py --auto-app-path

# 3. Deterministic RPC benchmarks (S1 post-unlock, S2 address switch & tab round-trip, S3 idle poll budget):
flutter test -r expanded tool/benchmark/rpc_benchmark_test.dart

# 4. UI micro-benchmarks (pointer burst LockBloc/timer churn + 5 widget rebuild scenarios):
flutter test -r expanded tool/benchmark/ui_micro_benchmark_test.dart

# 5. Logger (SyriusFileLogSink) & Lottie (AssetLottie.load) micro-benchmarks:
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
