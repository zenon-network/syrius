# Syrius Performance & Codebase Comparison Report

## Run & Environment Metadata

- **Baseline**: `perf/syrius-speedup-and-trim@40a5b4006` (`40a5b4006a09e6cf97d2deebdb035929b92a792e`) · 2026-12-10T01:53:55Z · macOS 26.5.1 (25F80) arm64 · Apple M5 Max, 18 cores, 48 GiB RAM · Flutter `3.47.6` / Dart `3.13.5`
- **This PR**: `perf/syrius-speedup-and-trim@154aa58e5` (`154aa58e5845ef5ee46347a004263614ccddcb97`) · 2026-12-10T06:31:05Z · macOS 26.5.1 (25F80) arm64 · Apple M5 Max, 18 cores, 48 GiB RAM · Flutter `3.47.6` / Dart `3.13.5`

## Performance Delta Table

| Metric | Baseline | PR Base | This PR | PR Delta | Cumulative vs. Baseline | Goal (-50%) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Cold Start (First-Run): Net `main_start` → `access_ready` excl. intro wait (median) | 707.5 ms | 707.5 ms | 65.1 ms | -90.8% | -90.8% | ✅ Met (-90.8%) |
| Cold Start (First-Run): Net `main_start` → `access_ready` excl. intro wait (p95) | 709.0 ms | 709.0 ms | 73.7 ms | -89.6% | -89.6% | ✅ Met (-89.6%) |
| Cold Start (First-Run): Gross `main_start` → `access_ready` incl. intro wait (median) | 2,576.1 ms | 2,576.1 ms | 65.1 ms | -97.5% | -97.5% | Track (no reg.) |
| Cold Start (First-Run): `main_start` → `first_frame` (median) | 48.3 ms | 48.3 ms | 33.9 ms | -29.8% | -29.8% | 🟡 In Progress (-29.8%) |
| Cold Start (First-Run): `splash_lottie_load` span (median) | 643.4 ms | 643.4 ms | — | — | — | Target <= 321.7 ms |
| Cold Start (First-Run): `splash_init_app` span (median) | 7.0 ms | 7.0 ms | 18.6 ms | +164.4% | +164.4% | 🔴 Regressed (+164.4%) |
| Cold Start (First-Run): Outer Wall-Clock incl. intro wait (median) | 2,728.7 ms | 2,728.7 ms | 205.3 ms | -92.5% | -92.5% | Track (no reg.) |
| Cold Start (First-Run): Peak RSS (median) | 201.6 MiB | 201.6 MiB | 142.8 MiB | -29.2% | -29.2% | Track (no reg.) |
| Cold Start (First-Run): Peak Memory Footprint (median) | 1,638.6 MiB | 1,638.6 MiB | 560.1 MiB | -65.8% | -65.8% | ✅ Met (-65.8%) |
| Cold Start (Returning-User): Net `main_start` → `lock_ready` excl. intro wait (median) | 727.1 ms | 727.1 ms | 68.5 ms | -90.6% | -90.6% | ✅ Met (-90.6%) |
| Cold Start (Returning-User): Gross `main_start` → `lock_ready` incl. intro wait (median) | 2,595.7 ms | 2,595.7 ms | 68.5 ms | -97.4% | -97.4% | Track (no reg.) |
| Cold Start (Returning-User): Peak Memory Footprint (median) | 1,638.9 MiB | 1,638.9 MiB | 559.9 MiB | -65.8% | -65.8% | Track (no reg.) |
| RPC S1 (N=5): Immediate Unlock Simulated latency @ 20 ms/RPC (median) | 160.0 ms | 160.0 ms | 40.0 ms | -75.0% | -75.0% | ✅ Met (-75.0%) |
| RPC S1 (N=5): Total RPC Calls (incl. 5s sweep) | 31 | 31 | 26 | -16.1% | -16.1% | 🟡 In Progress (-16.1%) |
| RPC S1 (N=5): Duplicate RPC Calls (incl. 5s sweep) | 5 | 5 | 0 | -100.0% | -100.0% | ✅ Met (-100.0%) |
| RPC S1 (N=10): Total RPC Calls (incl. 5s sweep) | 51 | 51 | 41 | -19.6% | -19.6% | 🟡 In Progress (-19.6%) |
| RPC S2: Address Switch & Tab Round-Trip Total RPCs | 34 | 34 | 13 | -61.8% | -61.8% | ✅ Met (-61.8%) |
| RPC S2: Address Switch & Tab Round-Trip Duplicate RPCs | 10 | 10 | 0 | -100.0% | -100.0% | ✅ Met (-100.0%) |
| RPC S2: Address Switch & Tab Round-Trip Simulated latency @ 20 ms/RPC (median) | 240.0 ms | 240.0 ms | 180.0 ms | -25.0% | -25.0% | Track (no reg.) |
| RPC S3: Idle Unlocked Background RPC Rate | 8.0 /min | 8.0 /min | 4.0 /min | -50.0% | -50.0% | ✅ Met (-50.0%) |
| RPC S3: Locked Background RPC Rate | 6.0 /min | 6.0 /min | 0.0 /min | -100.0% | -100.0% | ✅ Met (-100.0%) |
| RPC S3: Idle HTLC Sync Repo Reads/min (Unlocked, 0 swaps) | 24.0 /min | 24.0 /min | 1.0 /min | -95.8% | -95.8% | ✅ Met (-95.8%) |
| UI Micro: Pointer-Burst (500 moves) CPU (median) | 70.31 ms | 70.31 ms | 34.31 ms | -51.2% | -51.2% | ✅ Met (-51.2%) |
| UI Micro: Pointer-Burst `LockBloc` Events | 541 | 541 | 1 | -99.8% | -99.8% | ✅ Met (-99.8%) |
| UI Micro: Pointer-Burst Timer Recreations | 541 | 541 | 0 | -100.0% | -100.0% | ✅ Met (-100.0%) |
| UI Micro: Dashboard 200-Row Scroll CPU (median) | 121.27 ms | 121.27 ms | 96.75 ms | -20.2% | -20.2% | 🟡 In Progress (-20.2%) |
| UI Profile (`--profile`): Idle Dashboard Frames (2s, test binding) | 106 | 106 | 105 | -0.9% | -0.9% | Track (no reg.) |
| UI Profile (`--profile`): Idle Dashboard Frame Build p95 | 0.22 ms | 0.22 ms | 0.24 ms | +8.6% | +8.6% | Track (no reg.) |
| UI Profile (`--profile`): Pointer-Burst Frame Build p95 | 0.57 ms | 0.57 ms | 0.65 ms | +14.4% | +14.4% | Track (no reg.) |
| UI Profile (`--profile`): Dashboard Scroll Frame Build p95 | 3.87 ms | 3.87 ms | 2.02 ms | -47.8% | -47.8% | Track (no reg.) |
| I/O Logger: 1,000 Redacted Log Lines (median) | 464.2 ms | 464.2 ms | 114.6 ms | -75.3% | -75.3% | ✅ Met (-75.3%) |
| I/O Logger: Throughput (lines/sec) | 2,154 lines/s | 2,154 lines/s | 8,731 lines/s | +305.3% | +305.3% | ✅ Met (+305.3%) |
| Assets Lottie: `ic_anim_splash.json` Full `AssetLottie.load` (median) | 603.8 ms | 603.8 ms | 0.0 ms | -100.0% | -100.0% | ✅ Met (-100.0%) |
| Assets Lottie: `ic_anim_welcome.json` Full `AssetLottie.load` (median) | 103.5 ms | 103.5 ms | 32.4 ms | -68.7% | -68.7% | ✅ Met (-68.7%) |

## Codebase Trimming Table

| Metric | Baseline | PR Base | This PR | PR Delta | Cumulative vs. Baseline |
| --- | ---: | ---: | ---: | ---: | ---: |
| Hand-written Dart LOC (`lib/`) | 154,395 | 154,395 | 136,552 | -17,843 (-11.6%) | -17,843 (-11.6%) |
| Hand-written Dart files (`lib/`) | 894 | 894 | 661 | -233 (-26.1%) | -233 (-26.1%) |
| Hand-written Dart LOC (`test/`) | 121,452 | 121,452 | 122,554 | +1,102 (+0.9%) | +1,102 (+0.9%) |
| Hand-written Dart LOC (`integration_test/`) | 5,011 | 5,011 | 4,969 | -42 (-0.8%) | -42 (-0.8%) |
| Hand-written Dart LOC (`tool/`) | 3,675 | 3,675 | 3,724 | +49 (+1.3%) | +49 (+1.3%) |
| Hand-written Dart LOC (`tool/`, excl. `tool/benchmark/`) | 119 | 119 | 119 | 0 (+0.0%) | 0 (+0.0%) |
| Generated Dart LOC (`lib/`) | 17,097 | 17,097 | 13,010 | -4,087 (-23.9%) | -4,087 (-23.9%) |
| Generated Dart files (`lib/`) | 31 | 31 | 7 | -24 (-77.4%) | -24 (-77.4%) |
| Feature folders (`lib/rearchitecture/features/`) | 115 | 115 | 91 | -24 (-20.9%) | -24 (-20.9%) |
| Direct `dependencies` (`pubspec.yaml`) | 69 | 69 | 54 | -15 (-21.7%) | -15 (-21.7%) |
| Direct `dev_dependencies` (`pubspec.yaml`) | 12 | 12 | 11 | -1 (-8.3%) | -1 (-8.3%) |
| Total packages (`pubspec.lock`) | 284 | 284 | 268 | -16 (-5.6%) | -16 (-5.6%) |
| Transitive packages (`pubspec.lock`) | 203 | 203 | 203 | 0 (+0.0%) | 0 (+0.0%) |
| `assets/` total size (MiB) | 45.68 MiB | 45.68 MiB | 5.41 MiB | -40.27 MiB (-88.2%) | -40.27 MiB (-88.2%) |
| `assets/` file count | 27 | 27 | 20 | -7 (-25.9%) | -7 (-25.9%) |
| `assets/lottie/` total size (MiB) | 45.48 MiB | 45.48 MiB | 5.22 MiB | -40.26 MiB (-88.5%) | -40.26 MiB (-88.5%) |
| macOS `.app` total bundle size (MiB) | 157.82 MiB | 157.82 MiB | 116.01 MiB | -41.81 MiB (-26.5%) | -41.81 MiB (-26.5%) |
| macOS `flutter_assets` size (MiB) | 47.40 MiB | 47.40 MiB | 5.60 MiB | -41.81 MiB (-88.2%) | -41.81 MiB (-88.2%) |
| macOS `flutter_vector_icons` fonts (MiB) | 1.53 MiB | 1.53 MiB | 0.00 MiB | -1.53 MiB (-100.0%) | -1.53 MiB (-100.0%) |

_Pre-Stage-1 `develop@6f8a7d227` reference (before adding opt-in perf tracing and `tool/benchmark/`): `153,809` hand-written LOC across `892` files in `lib/`, `17,097` generated LOC across `31` files in `lib/`, and `119` hand-written LOC in `tool/`._

## Detailed Breakdowns

### Cold-Start Spans & Milestones Breakdown (First-Run)

#### Process Wall-Clock & Memory

| Metric | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Outer wall-clock incl. intro wait (`ms`) | 2,728.7 ms | 2,735.9 ms | 205.3 ms | 215.2 ms | -92.5% |
| Net cold start excl. intro wait (`ms`) | 707.5 ms | 709.0 ms | 65.1 ms | 73.7 ms | -90.8% |
| Peak RSS (`MiB`) | 201.6 MiB | 202.6 MiB | 142.8 MiB | 143.5 MiB | -29.2% |
| Peak memory footprint (`MiB`) | 1,638.6 MiB | 1,652.1 MiB | 560.1 MiB | 594.4 MiB | -65.8% |

#### Milestones (`t_ms` from `main_start`)

| Name | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_start` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | +0.0% |
| `run_app` | 44.6 ms | 47.0 ms | 30.5 ms | 34.3 ms | -31.6% |
| `first_frame` | 48.3 ms | 50.6 ms | 33.9 ms | 37.6 ms | -29.8% |
| `splash_done` | 2,564.3 ms | 2,567.1 ms | 54.3 ms | 65.2 ms | -97.9% |
| `access_ready` | 2,576.1 ms | 2,578.1 ms | 65.1 ms | 73.7 ms | -97.5% |

#### Spans (`dur_ms`)

| Name | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `binding_init` | 0.1 ms | 0.1 ms | 0.1 ms | 0.1 ms | -1.8% |
| `znn_paths_init` | 0.4 ms | 0.4 ms | 0.4 ms | 0.4 ms | -1.5% |
| `purge_legacy_hydrated` | 1.1 ms | 1.1 ms | 10.0 ms | 10.6 ms | +832.0% |
| `hive_and_logger_init` | 0.1 ms | 0.1 ms | 0.0 ms | 0.0 ms | -82.2% |
| `host_window_init` | 29.7 ms | 31.1 ms | 1.4 ms | 30.0 ms | -95.3% |
| `wc_create_and_setup_sl` | 0.4 ms | 0.4 ms | 0.3 ms | 0.4 ms | -11.6% |
| `notifications_and_tray` | 8.2 ms | 8.2 ms | 9.9 ms | 10.6 ms | +20.6% |
| `community_nodes_and_prefs` | 4.6 ms | 5.6 ms | 29.5 ms | 33.2 ms | +540.9% |
| `run_app` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | +55.6% |
| `splash_lottie_load` | 643.4 ms | 645.2 ms | — | — | — |
| `splash_intro_wait` | 1,869.1 ms | 1,869.4 ms | — | — | — |
| `init_wallet_path` | 2.6 ms | 4.2 ms | 18.4 ms | 23.7 ms | +619.0% |
| `init_set_node` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | +100.0% |
| `init_load_db_nodes` | 1.1 ms | 1.6 ms | 0.0 ms | 0.0 ms | -98.8% |
| `init_hive_boxes` | 1.9 ms | 2.6 ms | — | — | — |
| `splash_init_app` | 7.0 ms | 7.7 ms | 18.6 ms | 28.8 ms | +164.4% |

#### Derived Intervals (`ms`)

| Name | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_to_run_app` | 44.6 ms | 47.0 ms | 30.5 ms | 34.3 ms | -31.6% |
| `main_to_first_frame` | 48.3 ms | 50.6 ms | 33.9 ms | 37.6 ms | -29.8% |
| `main_to_splash_done` | 2,564.3 ms | 2,567.1 ms | 54.3 ms | 65.2 ms | -97.9% |
| `main_to_access_ready` | 2,576.1 ms | 2,578.1 ms | 65.1 ms | 73.7 ms | -97.5% |
| `run_app_to_first_frame` | 3.6 ms | 3.7 ms | 3.3 ms | 3.4 ms | -8.7% |
| `first_frame_to_access_ready` | 2,526.3 ms | 2,531.0 ms | 29.3 ms | 37.2 ms | -98.8% |
| `net_main_to_access_ready` | 707.5 ms | 709.0 ms | 65.1 ms | 73.7 ms | -90.8% |
| `net_cold_start_ms` | 707.5 ms | 709.0 ms | 65.1 ms | 73.7 ms | -90.8% |

### Cold-Start Spans & Milestones Breakdown (Returning-User `lock_ready`)

#### Process Wall-Clock & Memory

| Metric | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Outer wall-clock incl. intro wait (`ms`) | 2,752.4 ms | 2,783.9 ms | 208.2 ms | 216.5 ms | -92.4% |
| Net cold start excl. intro wait (`ms`) | 727.1 ms | 757.7 ms | 68.5 ms | 76.9 ms | -90.6% |
| Peak RSS (`MiB`) | 202.2 MiB | 204.1 MiB | 144.7 MiB | 145.0 MiB | -28.4% |
| Peak memory footprint (`MiB`) | 1,638.9 MiB | 1,652.3 MiB | 559.9 MiB | 594.4 MiB | -65.8% |

#### Milestones (`t_ms` from `main_start`)

| Name | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_start` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | +0.0% |
| `run_app` | 44.1 ms | 48.5 ms | 27.5 ms | 33.5 ms | -37.6% |
| `first_frame` | 47.8 ms | 52.3 ms | 30.8 ms | 37.0 ms | -35.6% |
| `splash_done` | 2,567.1 ms | 2,602.9 ms | 49.6 ms | 62.8 ms | -98.1% |
| `lock_ready` | 2,595.7 ms | 2,627.0 ms | 68.5 ms | 76.9 ms | -97.4% |

#### Spans (`dur_ms`)

| Name | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `binding_init` | 0.1 ms | 0.2 ms | 0.1 ms | 0.1 ms | -2.6% |
| `znn_paths_init` | 0.2 ms | 0.2 ms | 0.1 ms | 0.2 ms | -3.9% |
| `purge_legacy_hydrated` | 1.1 ms | 1.2 ms | 9.3 ms | 9.8 ms | +765.8% |
| `hive_and_logger_init` | 0.2 ms | 0.2 ms | 0.0 ms | 0.0 ms | -86.5% |
| `host_window_init` | 25.4 ms | 30.5 ms | 26.1 ms | 31.6 ms | +2.7% |
| `wc_create_and_setup_sl` | 0.4 ms | 0.5 ms | 0.3 ms | 0.4 ms | -18.8% |
| `notifications_and_tray` | 11.2 ms | 23.5 ms | 9.3 ms | 9.7 ms | -17.0% |
| `community_nodes_and_prefs` | 4.6 ms | 11.5 ms | 26.8 ms | 32.7 ms | +482.8% |
| `run_app` | 0.0 ms | 0.0 ms | 0.0 ms | 0.0 ms | +44.4% |
| `splash_lottie_load` | 644.6 ms | 680.1 ms | — | — | — |
| `splash_intro_wait` | 1,869.1 ms | 1,869.5 ms | — | — | — |
| `init_wallet_path` | 1.8 ms | 2.5 ms | 17.1 ms | 24.9 ms | +834.3% |
| `init_set_node` | 0.1 ms | 0.1 ms | 0.0 ms | 0.0 ms | -45.9% |
| `init_load_db_nodes` | 1.3 ms | 1.7 ms | 0.0 ms | 0.0 ms | -99.2% |
| `init_hive_boxes` | 2.2 ms | 6.2 ms | — | — | — |
| `splash_init_app` | 6.2 ms | 10.3 ms | 18.0 ms | 25.7 ms | +190.1% |

#### Derived Intervals (`ms`)

| Name | Baseline Med | Baseline p95 | This PR Med | This PR p95 | Delta (Med) |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main_to_run_app` | 44.1 ms | 48.5 ms | 27.5 ms | 33.5 ms | -37.6% |
| `main_to_first_frame` | 47.8 ms | 52.3 ms | 30.8 ms | 37.0 ms | -35.6% |
| `main_to_splash_done` | 2,567.1 ms | 2,602.9 ms | 49.6 ms | 62.8 ms | -98.1% |
| `main_to_lock_ready` | 2,595.7 ms | 2,627.0 ms | 68.5 ms | 76.9 ms | -97.4% |
| `run_app_to_first_frame` | 3.7 ms | 3.8 ms | 3.3 ms | 3.7 ms | -10.7% |
| `first_frame_to_lock_ready` | 2,542.5 ms | 2,578.3 ms | 36.1 ms | 41.2 ms | -98.6% |
| `net_main_to_lock_ready` | 727.1 ms | 757.7 ms | 68.5 ms | 76.9 ms | -90.6% |
| `net_cold_start_ms` | 727.1 ms | 757.7 ms | 68.5 ms | 76.9 ms | -90.6% |

### RPC Scenarios Breakdown (S1 / S2 / S3)

#### S1 — Post-Unlock → Dashboard Populated (Simulated @ 20 ms/RPC)

| Addresses | Base Sim Lat | PR Sim Lat | Sim Delta | Base RPCs | PR RPCs | RPC Delta | Base Dups | PR Dups |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `n1` | 80.0 ms | 40.0 ms | -50.0% | 15 | 14 | -6.7% | 1 | 0 |
| `n5` | 160.0 ms | 40.0 ms | -75.0% | 31 | 26 | -16.1% | 5 | 0 |
| `n10` | 260.0 ms | 60.0 ms | -76.9% | 51 | 41 | -19.6% | 10 | 0 |

#### S2 (Address Switch & Tab Round-Trip) & S3 (Background Idle Poll Budget)

| Metric | Baseline | This PR | Delta |
| --- | ---: | ---: | ---: |
| S2: Address Switch RPCs | 9 | 6 | -33.3% |
| S2: Tab Round-Trip RPCs | 25 | 7 | -72.0% |
| S2: Total RPCs | 34 | 13 | -61.8% |
| S2: Duplicate RPCs | 10 | 0 | -100.0% |
| S2: Total Simulated latency @ 20 ms/RPC (median) | 240.0 ms | 180.0 ms | -25.0% |
| S3: Unlocked Idle RPCs/min | 8.0 /min | 4.0 /min | -50.0% |
| S3: Locked Idle RPCs/min | 6.0 /min | 0.0 /min | -100.0% |
| S3: HTLC Sync Repo Reads/min (Unlocked) | 24.0 /min | 1.0 /min | -95.8% |
| S3: HTLC Sync Repo Reads/min (Locked) | 24.0 /min | 1.0 /min | -95.8% |

#### S2 Per-Step RPC Sample

| Step | Baseline RPCs | This PR RPCs | Delta |
| --- | ---: | ---: | ---: |
| `address_switch` | 9 | 6 | -33.3% |
| `pillars` | 8 | 4 | -50.0% |
| `settings` | 7 | 1 | -85.7% |
| `tokens` | 7 | 2 | -71.4% |
| `dashboard_return` | 3 | 0 | -100.0% |

### Profile UI Frame Timings (`--profile` macOS)

_Dropped frames use the 60 Hz reference frame budget (`16.67 ms`). `dashboard_idle_2s` observes a 2s real-time window under `IntegrationTestWidgetsFlutterBinding` (`fullyLive`) without manual `tester.pump()` calls; tracked only because production ambient animations are gated off under test bindings and `fullyLive` latches vsync frames after any scheduled frame._

| Scenario | Base Build p95 | PR Build p95 | Build Delta | Base Raster p95 | PR Raster p95 | Raster Delta | Base Dropped | PR Dropped |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `dashboard_idle_2s` | 0.22 ms | 0.24 ms | +8.6% | 1.68 ms | 1.78 ms | +6.1% | 0 | 0 |
| `pointer_burst_500` | 0.57 ms | 0.65 ms | +14.4% | 1.62 ms | 1.75 ms | +7.8% | 0 | 0 |
| `dashboard_scroll_200` | 3.87 ms | 2.02 ms | -47.8% | 1.55 ms | 0.70 ms | -55.0% | 0 | 0 |
| `transfer_typing` | 0.55 ms | 0.76 ms | +38.6% | 1.32 ms | 1.51 ms | +14.3% | 0 | 0 |
| `pillars_scroll_sort` | 0.80 ms | 0.83 ms | +3.8% | 1.57 ms | 1.87 ms | +19.1% | 0 | 0 |
| `tokens_scroll_search` | 1.71 ms | 0.61 ms | -64.4% | 1.33 ms | 1.51 ms | +13.3% | 0 | 0 |
| `settings_open` | 2.20 ms | 0.70 ms | -68.1% | 1.24 ms | 1.32 ms | +6.2% | 1 | 1 |

### UI Micro-Benchmarks Breakdown

#### Pointer-Burst (500 hover/move + 20 scroll + 20 key events)

| Metric | Baseline | This PR | Delta |
| --- | ---: | ---: | ---: |
| `LockBloc` events | 541 | 1 | -99.8% |
| `LockBloc` emissions | 541 | 1 | -99.8% |
| Auto-lock timer recreations | 541 | 0 | -100.0% |
| Burst CPU (median) | 70.31 ms | 34.31 ms | -51.2% |

#### Widget Rebuilds & List Build

| Scenario | Base CPU Med | PR CPU Med | CPU Delta | Base Rebuilds | PR Rebuilds | Rebuild Delta |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `dashboard_scroll_200` | 121.27 ms | 96.75 ms | -20.2% | 3,773 | 2,476 | -34.4% |
| `transfer_typing_48` | 1,181.83 ms | 124.05 ms | -89.5% | 34,622 | 3,252 | -90.6% |
| `pillars_scroll_search_sort_150` | 213.89 ms | 141.98 ms | -33.6% | 22,030 | 6,449 | -70.7% |
| `tokens_scroll_search_200` | 152.52 ms | 82.09 ms | -46.2% | 5,314 | 3,281 | -38.3% |
| `settings_open` | 211.86 ms | 62.20 ms | -70.6% | 10,850 | 2,126 | -80.4% |

### Logger & Lottie Decode Micro-Benchmarks

#### Logger Micro-Benchmark (1,000 Redacted Log Lines)

| Metric | Baseline | This PR | Delta |
| --- | ---: | ---: | ---: |
| 1,000 log lines elapsed (median) | 464.2 ms | 114.6 ms | -75.3% |
| 1,000 log lines elapsed (p95) | 470.8 ms | 123.1 ms | -73.9% |
| Throughput (lines/sec) | 2,154 lines/s | 8,731 lines/s | +305.3% |
| Total bytes written | 149,191 | 149,200 | +0.0% |

#### Lottie Asset Decode Micro-Benchmark (`AssetLottie.load` incl. embedded images)

| Asset | Base Size | PR Size | Size Delta | Base Load Med | PR Load Med | Decode Delta |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `ic_anim_splash.json` | 9.53 MiB | 0.00 MiB | -100.0% | 603.8 ms | 0.0 ms | -100.0% |
| `ic_anim_welcome.json` → `.lottie` | 17.03 MiB | 0.54 MiB | -96.8% | 103.5 ms | 32.4 ms | -68.7% |
| `ic_anim_map.json` → `.lottie` | 9.32 MiB | 0.04 MiB | -99.6% | 58.9 ms | 29.3 ms | -50.2% |
| `ic_anim_pillar.json` → `.lottie` | 2.27 MiB | 1.03 MiB | -54.5% | 116.1 ms | 59.3 ms | -48.9% |
| `ic_anim_sentinel.json` → `.lottie` | 3.75 MiB | 1.78 MiB | -52.7% | 110.8 ms | 76.6 ms | -30.9% |
| `ic_anim_zts.json` → `.lottie` | 3.31 MiB | 1.81 MiB | -45.3% | 106.0 ms | 66.3 ms | -37.5% |

### Lottie Assets Size Breakdown

| Lottie Asset | Baseline Bytes | Baseline MB | This PR Bytes | This PR MB | Delta |
| --- | ---: | ---: | ---: | ---: | ---: |
| `ic_anim_welcome.json` → `.lottie` | 17,861,056 | 17.861 MB | 566,888 | 0.567 MB | -96.8% |
| `ic_anim_splash.json` | 9,987,754 | 9.988 MB | — | — | — |
| `ic_anim_map.json` → `.lottie` | 9,775,698 | 9.776 MB | 42,883 | 0.043 MB | -99.6% |
| `ic_anim_sentinel.json` → `.lottie` | 3,935,342 | 3.935 MB | 1,861,892 | 1.862 MB | -52.7% |
| `ic_anim_zts.json` → `.lottie` | 3,473,534 | 3.474 MB | 1,901,358 | 1.901 MB | -45.3% |
| `ic_anim_pillar.json` → `.lottie` | 2,380,765 | 2.381 MB | 1,083,344 | 1.083 MB | -54.5% |
| `ic_anim_eye.json` → `.lottie` | 261,790 | 0.262 MB | 1,950 | 0.002 MB | -99.3% |
| `ic_anim_no_data.json` | 11,072 | 0.011 MB | 11,072 | 0.011 MB | +0.0% |
| `ic_anim_plasma_generation.json` | 4,124 | 0.004 MB | 4,124 | 0.004 MB | +0.0% |

## Methodology & Limitations

- **Debug JIT micro-benchmarks vs. `--release` / `--profile` AOT**: `rpc`, `ui_micro`, and `io_and_assets` run under `flutter test` (Dart VM JIT, headless `TestWidgetsFlutterBinding`, no GPU rasterization). Their timings are intended for deterministic before/after relative deltas; real AOT CPU/memory and Metal GPU frame timings come from `--release` cold-start runs and `--profile` `flutter drive`.
- **Net vs. Gross cold start**: `SplashScreen` holds a fixed `Timer(composition.duration)` (~1,867 ms for `ic_anim_splash.json`). The `-50%` cold-start goal targets **Net Cold Start** (`main_start -> access_ready` / `lock_ready` minus `splash_intro_wait`), while **Gross Cold Start** and **Outer Wall-Clock** remain tracked headline rows.
- **Simulated RPC clock**: RPC scenarios (`S1`, `S2`, `S3`) run against `BenchmarkFakeWsClient` under Flutter's `FakeAsync` clock with synthetic `20 ms/RPC` delay and zero network/TLS/DNS jitter. Latency rows are labeled `Simulated latency @ 20 ms/RPC`; primary S2 goals target RPC and duplicate counts.
- **Warm OS disk / page cache**: Cold-start measurements discard 1 warmup launch and run 7 sequential launches on a live workstation; dyld shared cache and asset pages are warm in OS RAM (measuring warm-cache process cold start rather than post-reboot cold disk reads).
- **macOS isolation limits (`HOME` + `CFFIXED_USER_HOME`)**: Each cold-start run sets both `HOME` and `CFFIXED_USER_HOME` to a fresh `tempfile.mkdtemp` directory (isolating `~/Library/znn`, `NSHomeDirectory()`, and Application Support). macOS Keychain items, `NSUserDefaults` (`cfprefsd`), and host `TMPDIR` are not sandboxed per run.
- **Returning-user unlock boundary**: The returning-user cold-start suite (`--exit-after lock_ready`) generates a synthetic non-secret dummy keystore and Hive preferences at benchmark time inside each isolated temp `HOME` to measure startup through `LockTabChild` wallet discovery and first paint. Interactive Argon2id password entry and live node unlock are not automated in the cold-start binary runner (post-unlock RPC fan-out is measured in `rpc_benchmark_test.dart` S1).
- **Frame budget & binary units**: `--profile` dropped-frame counts use the **60 Hz reference frame budget (`16.67 ms`)** (120 Hz ProMotion displays have an `8.33 ms` refresh interval). Memory, `.app` bundle, and asset tables use binary **MiB** (`1,048,576` bytes); SI **MB** (`1,000,000` bytes) is explicitly labeled `MB (SI)` where shown.
- **Test-binding ambient animation gating**: Production ambient animations (`SyriusHeroBanner`, `_PulsingStatusDot`, `_HiddenBalanceEye`, plasma animations) are gated on `WidgetsBinding.instance is WidgetsFlutterBinding`, so `flutter test` and `IntegrationTestWidgetsFlutterBinding` (`flutter drive`) run with ambient animations disabled, and `fullyLive` latches vsync frames after any scheduled frame. `dashboard_idle_2s` is therefore tracked for regression awareness rather than as a `-50%` goal row.
- **dotLottie (`.lottie`) & 680px Retina raster resampling**: Pure-vector Lotties (`welcome`, `map`, `eye`) are losslessly minified and ZIP-packaged as `.lottie` archives; raster-flipbook Lotties (`pillar`, `sentinel`, `zts`) are resampled from `1000×1000` PNGs to `680×680` (2× Retina native resolution for the `340px` success heroes) preserving full alpha transparency and exact `800×800` composition bounds. In comparisons, `compare_baseline.py` pairs exact filenames first and falls back to shared filename stems (`.json` → `.lottie`), and `io_and_assets` emits `null` (`—`) for raw UTF-8 `json_decode_ms` on binary `.lottie` archives.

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
