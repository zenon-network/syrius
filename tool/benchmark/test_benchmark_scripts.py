#!/usr/bin/env python3
"""Unit tests for the Syrius benchmark runner, metrics, and comparator scripts."""

from __future__ import annotations

import contextlib
import io
import json
import os
import stat
import sys
import tempfile
import textwrap
import time
import unittest
from pathlib import Path
from unittest import mock

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import bench_utils  # noqa: E402
import codebase_metrics  # noqa: E402
import compare_baseline  # noqa: E402
import run_all  # noqa: E402
import run_cold_start  # noqa: E402


def _make_sample_snapshot(
    *,
    commit: str = "6f8a7d227",
    branch: str = "develop",
    access_ready_med: float = 2600.0,
    access_ready_p95: float = 2850.0,
    first_frame_med: float = 420.0,
    splash_lottie_med: float = 650.0,
    splash_init_med: float = 480.0,
    wall_med: float = 2800.0,
    rss_med: float = 240.0,
    lib_hand_loc: int = 153809,
    lib_hand_files: int = 892,
    direct_deps: int = 69,
    total_lock_pkgs: int = 284,
    transitive_pkgs: int = 203,
    assets_mb: float = 47.899,
    lottie_mb: float = 47.691,
    bundle_mib: float = 222.63,
    flutter_assets_mib: float = 47.38,
    fvi_fonts_mib: float = 1.48,
    s1_n5_wall: float = 260.0,
    s1_n5_rpcs: int = 31,
    s1_n5_dups: int = 7,
    s2_rpcs: int = 44,
    s2_wall: float = 340.0,
    s3_unlocked_rpm: float = 8.0,
    s3_locked_rpm: float = 6.0,
    s3_htlc_qpm: float = 24.0,
    pointer_cpu_ms: float = 42.0,
    pointer_events: int = 540,
    timer_recreations: int = 540,
    idle_build_p95: float = 6.4,
    logger_ms: float = 1200.0,
    logger_lps: float = 833.0,
    splash_decode_ms: float = 180.0,
    welcome_decode_ms: float = 240.0,
) -> dict:
    return {
        "schema_version": "1.0",
        "generated_at_utc": "2026-12-10T00:00:00Z",
        "ok": True,
        "environment": {
            "timestamp_utc": "2026-12-10T00:00:00Z",
            "git": {
                "commit": commit + "0000000",
                "short_commit": commit,
                "branch": branch,
                "dirty": False,
            },
            "os": {
                "system": "Darwin",
                "release": "25.5.0",
                "machine": "arm64",
                "macos_product_version": "26.5.1",
            },
            "hardware": {
                "cpu_model": "Apple M5 Max",
                "cpu_cores": 18,
                "ram_gib": 48.0,
            },
            "toolchain": {
                "flutter": {"version": "3.47.6", "dart_sdk_version": "3.13.5"},
                "dart_version": "Dart SDK version: 3.13.5",
                "python_version": "3.9.6",
            },
        },
        "codebase_metrics": {
            "schema_version": "1.0",
            "dart": {
                "scopes": {
                    "lib": {
                        "hand_written": {"files": lib_hand_files, "loc": lib_hand_loc},
                        "generated": {"files": 31, "loc": 17097},
                        "total": {"files": lib_hand_files + 31, "loc": lib_hand_loc + 17097},
                    },
                    "test": {
                        "hand_written": {"files": 240, "loc": 121138},
                        "generated": {"files": 0, "loc": 0},
                        "total": {"files": 240, "loc": 121138},
                    },
                    "integration_test": {
                        "hand_written": {"files": 39, "loc": 4800},
                        "generated": {"files": 8, "loc": 610},
                        "total": {"files": 47, "loc": 5410},
                    },
                    "tool": {
                        "hand_written": {"files": 5, "loc": 1200},
                        "generated": {"files": 0, "loc": 0},
                        "total": {"files": 5, "loc": 1200},
                    },
                },
                "rearchitecture_features": {"folder_count": 115, "folders": []},
            },
            "dependencies": {
                "pubspec": {
                    "direct_dependencies_count": direct_deps,
                    "dev_dependencies_count": 12,
                    "dependency_overrides_count": 1,
                },
                "lockfile": {
                    "total_packages_count": total_lock_pkgs,
                    "direct_main_count": direct_deps,
                    "direct_dev_count": 12,
                    "transitive_count": transitive_pkgs,
                },
            },
            "assets": {
                "total_files": 27,
                "total_bytes": int(assets_mb * 1_000_000),
                "total_mb": assets_mb,
                "total_mib": round(assets_mb * 1_000_000 / (1024 * 1024), 3),
                "by_subdir": {
                    "assets/lottie": {
                        "file_count": 9,
                        "bytes": int(lottie_mb * 1_000_000),
                        "mb": lottie_mb,
                        "mib": round(lottie_mb * 1_000_000 / (1024 * 1024), 3),
                    }
                },
                "lottie_files": [
                    {
                        "name": "ic_anim_welcome.json",
                        "bytes": 17861056,
                        "mb": 17.861,
                        "mib": 17.034,
                    },
                    {
                        "name": "ic_anim_splash.json",
                        "bytes": 9987754,
                        "mb": 9.988,
                        "mib": 9.525,
                    },
                ],
            },
            "app_bundle": {
                "exists": True,
                "total_mib": bundle_mib,
                "flutter_assets": {"mib": flutter_assets_mib},
                "flutter_vector_icons_fonts": {"mib": fvi_fonts_mib},
            },
        },
        "cold_start": {
            "config": {"mode": "release", "exit_after": "access_ready", "runs": 7, "warmup": 1},
            "bundle_size_mb": bundle_mib,
            "summary": {
                "successful_runs": 7,
                "failed_runs": 0,
                "wall_clock_ms": {"n": 7, "median": wall_med, "p95": wall_med + 100, "min": wall_med - 50, "max": wall_med + 150, "mean": wall_med},
                "peak_rss_mb": {"n": 7, "median": rss_med, "p95": rss_med + 10, "min": rss_med - 5, "max": rss_med + 12, "mean": rss_med},
                "milestones_ms": {
                    "main_start": {"n": 7, "median": 0.0, "p95": 0.0, "min": 0.0, "max": 0.0, "mean": 0.0},
                    "run_app": {"n": 7, "median": 180.0, "p95": 200.0, "min": 170.0, "max": 205.0, "mean": 182.0},
                    "first_frame": {"n": 7, "median": first_frame_med, "p95": first_frame_med + 30, "min": first_frame_med - 10, "max": first_frame_med + 40, "mean": first_frame_med},
                    "access_ready": {"n": 7, "median": access_ready_med, "p95": access_ready_p95, "min": access_ready_med - 50, "max": access_ready_p95 + 20, "mean": access_ready_med},
                },
                "spans_ms": {
                    "splash_lottie_load": {"n": 7, "median": splash_lottie_med, "p95": splash_lottie_med + 40, "min": splash_lottie_med - 20, "max": splash_lottie_med + 50, "mean": splash_lottie_med},
                    "splash_init_app": {"n": 7, "median": splash_init_med, "p95": splash_init_med + 30, "min": splash_init_med - 15, "max": splash_init_med + 40, "mean": splash_init_med},
                },
                "derived_ms": {
                    "main_to_first_frame": {"n": 7, "median": first_frame_med, "p95": first_frame_med + 30, "min": first_frame_med - 10, "max": first_frame_med + 40, "mean": first_frame_med},
                    "main_to_access_ready": {"n": 7, "median": access_ready_med, "p95": access_ready_p95, "min": access_ready_med - 50, "max": access_ready_p95 + 20, "mean": access_ready_med},
                },
            },
            "runs": [],
        },
        "benchmarks": {
            "rpc": {
                "status": "ok",
                "data": {
                    "suite": "rpc",
                    "s1_post_unlock": {
                        "n1": {
                            "immediate_rpc_count": 14,
                            "immediate_duplicate_rpc_count": 1,
                            "immediate_wall_ms": {"n": 10, "min": 115, "median": 120, "p95": 130, "max": 132, "mean": 121},
                            "post_5s_sweep_total_rpc_count": 15,
                            "post_5s_sweep_duplicate_rpc_count": 2,
                        },
                        "n5": {
                            "immediate_rpc_count": s1_n5_rpcs - 5,
                            "immediate_duplicate_rpc_count": max(0, s1_n5_dups - 5),
                            "immediate_wall_ms": {"n": 10, "min": s1_n5_wall - 10, "median": s1_n5_wall, "p95": s1_n5_wall + 15, "max": s1_n5_wall + 20, "mean": s1_n5_wall},
                            "post_5s_sweep_total_rpc_count": s1_n5_rpcs,
                            "post_5s_sweep_duplicate_rpc_count": s1_n5_dups,
                        },
                        "n10": {
                            "immediate_rpc_count": 41,
                            "immediate_duplicate_rpc_count": 3,
                            "immediate_wall_ms": {"n": 10, "min": 350, "median": 370, "p95": 395, "max": 400, "mean": 372},
                            "post_5s_sweep_total_rpc_count": 51,
                            "post_5s_sweep_duplicate_rpc_count": 13,
                        },
                    },
                    "s2_address_switch_and_tab_roundtrip": {
                        "address_switch_rpc_count": 12,
                        "tab_roundtrip_rpc_count": s2_rpcs - 12,
                        "total_rpc_count": s2_rpcs,
                        "total_duplicate_rpc_count": 9,
                        "total_wall_ms": {"n": 10, "min": s2_wall - 10, "median": s2_wall, "p95": s2_wall + 20, "max": s2_wall + 25, "mean": s2_wall},
                    },
                    "s3_background_idle_poll_budget": {
                        "unlocked_rpcs_per_min": s3_unlocked_rpm,
                        "locked_rpcs_per_min": s3_locked_rpm,
                        "htlc_sqlcipher_queries_per_min_unlocked": s3_htlc_qpm,
                        "htlc_sqlcipher_queries_per_min_locked": s3_htlc_qpm,
                    },
                },
            },
            "ui_micro": {
                "status": "ok",
                "data": {
                    "suite": "ui_micro",
                    "pointer_burst": {
                        "lock_bloc_events": pointer_events,
                        "lock_bloc_emissions": pointer_events,
                        "auto_lock_timer_recreations": timer_recreations,
                        "burst_cpu_ms": {"n": 10, "min": pointer_cpu_ms - 2, "median": pointer_cpu_ms, "p95": pointer_cpu_ms + 5, "max": pointer_cpu_ms + 7, "mean": pointer_cpu_ms},
                    },
                    "widget_rebuilds": {
                        "dashboard_scroll_200": {
                            "cpu_ms": {"n": 10, "min": 18.0, "median": 20.5, "p95": 24.0, "max": 25.0, "mean": 20.8},
                            "widget_rebuilds": 412,
                        }
                    },
                },
            },
            "io_and_assets": {
                "status": "ok",
                "data": {
                    "suite": "io_and_assets",
                    "logger_1000_lines": {
                        "elapsed_ms": {"n": 10, "min": logger_ms - 50, "median": logger_ms, "p95": logger_ms + 80, "max": logger_ms + 100, "mean": logger_ms},
                        "lines_per_sec": logger_lps,
                        "total_bytes_written": 185000,
                    },
                    "lottie_decode": {
                        "total_size_bytes": 47675939,
                        "total_lottie_parse_median_ms": splash_decode_ms + welcome_decode_ms,
                        "assets": [
                            {
                                "path": "assets/lottie/ic_anim_splash.json",
                                "size_bytes": 9987754,
                                "json_decode_ms": {"n": 10, "min": 25, "median": 30, "p95": 35, "max": 37, "mean": 30},
                                "lottie_parse_ms": {"n": 10, "min": 140, "median": 150, "p95": 165, "max": 170, "mean": 151},
                                "total_ms": {"n": 10, "min": splash_decode_ms - 10, "median": splash_decode_ms, "p95": splash_decode_ms + 15, "max": splash_decode_ms + 20, "mean": splash_decode_ms},
                            },
                            {
                                "path": "assets/lottie/ic_anim_welcome.json",
                                "size_bytes": 17861056,
                                "json_decode_ms": {"n": 10, "min": 90, "median": 100, "p95": 115, "max": 120, "mean": 101},
                                "lottie_parse_ms": {"n": 10, "min": 130, "median": 140, "p95": 155, "max": 160, "mean": 141},
                                "total_ms": {"n": 10, "min": welcome_decode_ms - 10, "median": welcome_decode_ms, "p95": welcome_decode_ms + 15, "max": welcome_decode_ms + 20, "mean": welcome_decode_ms},
                            },
                        ],
                    },
                },
            },
            "ui_frame_timing": {
                "status": "ok",
                "data": {
                    "suite": "ui_frame_timing",
                    "scenarios": {
                        "dashboard_idle_120": {
                            "frame_count": 120,
                            "build_ms": {"n": 120, "min": 1.1, "median": 3.2, "p95": idle_build_p95, "max": 9.8, "mean": 3.5},
                            "raster_ms": {"n": 120, "min": 1.5, "median": 4.0, "p95": 7.1, "max": 11.2, "mean": 4.3},
                            "total_ms": {"n": 120, "min": 2.6, "median": 7.2, "p95": 13.5, "max": 19.0, "mean": 7.8},
                            "dropped_frames": 2,
                            "dropped_frame_pct": 1.67,
                        },
                        "pointer_burst_500": {
                            "frame_count": 60,
                            "build_ms": {"n": 60, "min": 2.0, "median": 5.5, "p95": 12.4, "max": 18.2, "mean": 6.1},
                            "raster_ms": {"n": 60, "min": 2.1, "median": 4.8, "p95": 8.9, "max": 12.0, "mean": 5.0},
                            "total_ms": {"n": 60, "min": 4.1, "median": 10.3, "p95": 21.3, "max": 28.0, "mean": 11.1},
                            "dropped_frames": 5,
                            "dropped_frame_pct": 8.33,
                        },
                        "dashboard_scroll_200": {
                            "frame_count": 90,
                            "build_ms": {"n": 90, "min": 2.4, "median": 6.1, "p95": 14.2, "max": 21.0, "mean": 6.8},
                            "raster_ms": {"n": 90, "min": 2.5, "median": 5.2, "p95": 9.4, "max": 13.8, "mean": 5.5},
                            "total_ms": {"n": 90, "min": 4.9, "median": 11.3, "p95": 23.6, "max": 32.0, "mean": 12.3},
                            "dropped_frames": 7,
                            "dropped_frame_pct": 7.78,
                        },
                    },
                },
            },
        },
    }


class TestStatsAndParsers(unittest.TestCase):
    def test_compute_stats_exact(self) -> None:
        stats = bench_utils.compute_stats([10.0, 20.0, 30.0, 40.0, 100.0])
        self.assertEqual(stats["n"], 5)
        self.assertEqual(stats["min"], 10.0)
        self.assertEqual(stats["max"], 100.0)
        self.assertEqual(stats["median"], 30.0)
        self.assertEqual(stats["mean"], 40.0)
        # Linear p95 on [10,20,30,40,100]: idx = 4 * 0.95 = 3.8 => 40 + 0.8*(100-40) = 88.0
        self.assertEqual(stats["p95"], 88.0)

        single = bench_utils.compute_stats([42.5])
        self.assertEqual(single["median"], 42.5)
        self.assertEqual(single["p95"], 42.5)
        self.assertEqual(single["stdev"], 0.0)

        with self.assertRaises(ValueError):
            bench_utils.compute_stats([])

    def test_parse_macos_time_l_rss_bytes(self) -> None:
        sample_stderr = textwrap.dedent(
            """\
                    2.41 real         1.35 user         0.42 sys
                     268435456  maximum resident set size
                             0  average shared memory size
                           512  page reclaims
                             4  page faults
                          1200  voluntary context switches
                           340  involuntary context switches
                     209715200  peak memory footprint
            """
        )
        parsed = bench_utils.parse_time_l_output(sample_stderr)
        self.assertAlmostEqual(parsed["real_s"], 2.41)
        self.assertAlmostEqual(parsed["user_s"], 1.35)
        self.assertAlmostEqual(parsed["sys_s"], 0.42)
        self.assertEqual(parsed["max_rss_bytes"], 268435456)
        self.assertEqual(parsed["peak_rss_mb"], 256.0)
        self.assertEqual(parsed["peak_memory_footprint_bytes"], 209715200)
        self.assertEqual(parsed["peak_memory_footprint_mb"], 200.0)
        self.assertEqual(parsed["page_reclaims"], 512)
        self.assertEqual(parsed["page_faults"], 4)

    def test_parse_syrius_perf_lines(self) -> None:
        stdout = textwrap.dedent(
            """\
            [SYRIUS_PERF] {"type":"milestone","name":"main_start","t_us":0}
            flutter: [SYRIUS_PERF] {"type":"span","name":"binding_init","start_us":100,"dur_us":15000}
            [SYRIUS_PERF] {"type":"span","name":"splash_lottie_load","start_us":200000,"dur_us":650000}
            [SYRIUS_PERF] {"type":"span","name":"splash_init_app","start_us":850000,"dur_us":420000}
            [SYRIUS_PERF] {"type":"milestone","name":"run_app","t_us":180000}
            [SYRIUS_PERF] {"type":"milestone","name":"first_frame","t_us":420000}
            [SYRIUS_PERF] {"type":"milestone","name":"access_ready","t_us":2600000}
            [SYRIUS_PERF] not-valid-json
            unrelated log line
            """
        )
        parsed = bench_utils.parse_syrius_perf_lines(stdout)
        self.assertEqual(parsed["event_count"], 7)
        self.assertEqual(parsed["parse_errors"], 1)
        self.assertEqual(parsed["milestones_ms"]["main_start"], 0.0)
        self.assertEqual(parsed["milestones_ms"]["run_app"], 180.0)
        self.assertEqual(parsed["milestones_ms"]["first_frame"], 420.0)
        self.assertEqual(parsed["milestones_ms"]["access_ready"], 2600.0)
        self.assertEqual(parsed["spans_ms"]["binding_init"], 15.0)
        self.assertEqual(parsed["spans_ms"]["splash_lottie_load"], 650.0)
        self.assertEqual(parsed["spans_ms"]["splash_init_app"], 420.0)
        self.assertEqual(parsed["derived_ms"]["main_to_access_ready"], 2600.0)
        self.assertEqual(parsed["derived_ms"]["run_app_to_first_frame"], 240.0)
        self.assertEqual(parsed["derived_ms"]["first_frame_to_access_ready"], 2180.0)

    def test_parse_bench_json_lines_and_merge(self) -> None:
        raw = textwrap.dedent(
            """\
            00:01 +0: loading tool/benchmark/rpc_benchmark_test.dart
            00:03 +1: [BENCH_JSON] {"suite":"rpc","s1_post_unlock":{"n5":{"post_5s_sweep_total_rpc_count":31}}}
            00:03 +1: All tests passed!
            """
        )
        records, errors = bench_utils.parse_bench_json_lines(raw)
        self.assertEqual(errors, 0)
        self.assertEqual(len(records), 1)
        merged = bench_utils.merge_bench_json_records(records)
        self.assertEqual(merged["suite"], "rpc")
        self.assertEqual(merged["s1_post_unlock"]["n5"]["post_5s_sweep_total_rpc_count"], 31)

    def test_measure_macos_app_bundle_deduplicates_framework_symlinks(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            app = Path(td) / "s y r i u s.app"
            fa = app / "Contents" / "Frameworks" / "App.framework" / "Versions" / "A" / "Resources" / "flutter_assets"
            fvi = fa / "packages" / "flutter_vector_icons" / "fonts"
            fvi.mkdir(parents=True)
            (fvi / "MaterialCommunityIcons.ttf").write_bytes(b"A" * 100_000)
            (fvi / "AntDesign.ttf").write_bytes(b"B" * 20_000)
            (fa / "AssetManifest.bin").write_bytes(b"C" * 5_000)
            macos_bin = app / "Contents" / "MacOS" / "s y r i u s"
            macos_bin.parent.mkdir(parents=True)
            macos_bin.write_bytes(b"D" * 50_000)

            # Create standard macOS framework symlinks that would double-count if followed.
            fw_dir = app / "Contents" / "Frameworks" / "App.framework"
            os.symlink("A", fw_dir / "Versions" / "Current")
            os.symlink("Versions/Current/Resources", fw_dir / "Resources")

            bundle = bench_utils.measure_macos_app_bundle(app)
            self.assertTrue(bundle["exists"])
            self.assertEqual(bundle["file_count"], 4)
            self.assertEqual(bundle["total_bytes"], 175_000)
            self.assertEqual(bundle["flutter_assets"]["bytes"], 125_000)
            self.assertEqual(bundle["flutter_assets"]["file_count"], 3)
            self.assertTrue(bundle["flutter_vector_icons_fonts"]["present"])
            self.assertEqual(bundle["flutter_vector_icons_fonts"]["file_count"], 2)
            self.assertEqual(bundle["flutter_vector_icons_fonts"]["bytes"], 120_000)


class TestCodebaseMetrics(unittest.TestCase):
    def test_classify_dart_files(self) -> None:
        self.assertEqual(codebase_metrics.classify_dart_file("lib/foo.g.dart", b""), "g_dart")
        self.assertEqual(codebase_metrics.classify_dart_file("lib/p2p_swap.freezed.dart", b""), "freezed_dart")
        self.assertEqual(codebase_metrics.classify_dart_file("lib/l10n/app_localizations_en.dart", b""), "l10n")
        self.assertIsNone(
            codebase_metrics.classify_dart_file(
                "lib/rearchitecture/utils/l10n/app_localizations_resolver.dart", b""
            )
        )
        self.assertEqual(
            codebase_metrics.classify_dart_file(
                "integration_test/features/send_transaction_test.dart",
                b"// GENERATED CODE - DO NOT MODIFY BY HAND\n",
            ),
            "bdd_generated",
        )
        self.assertIsNone(
            codebase_metrics.classify_dart_file(
                "integration_test/benchmarks/ui_frame_timing_benchmark_test.dart",
                b"import 'package:flutter_test/flutter_test.dart';\n",
            )
        )

    def test_live_repo_schema_and_invariants(self) -> None:
        repo_root = bench_utils.find_repo_root()
        data = codebase_metrics.collect_codebase_metrics(
            repo_root, include_toolchain=False
        )
        self.assertEqual(data["schema_version"], "1.0")
        for key in ("environment", "dart", "dependencies", "assets", "app_bundle"):
            self.assertIn(key, data)

        env = data["environment"]
        self.assertTrue(env["timestamp_utc"].endswith("Z"))
        self.assertIsNotNone(env["git"]["commit"])
        self.assertIsNotNone(env["hardware"]["cpu_cores"])

        for scope in codebase_metrics.DART_SCOPES:
            sc = data["dart"]["scopes"][scope]
            self.assertEqual(
                sc["total"]["files"],
                sc["hand_written"]["files"] + sc["generated"]["files"],
            )
            self.assertEqual(
                sc["total"]["loc"],
                sc["hand_written"]["loc"] + sc["generated"]["loc"],
            )
        self.assertGreater(data["dart"]["scopes"]["lib"]["hand_written"]["files"], 100)
        self.assertGreater(data["dart"]["scopes"]["lib"]["hand_written"]["loc"], 10_000)
        self.assertGreater(data["dart"]["rearchitecture_features"]["folder_count"], 10)

        pub = data["dependencies"]["pubspec"]
        lock = data["dependencies"]["lockfile"]
        self.assertGreater(pub["direct_dependencies_count"], 10)
        self.assertGreater(pub["dev_dependencies_count"], 1)
        self.assertEqual(
            lock["total_packages_count"],
            lock["direct_main_count"]
            + lock["direct_dev_count"]
            + lock["direct_overridden_count"]
            + lock["transitive_count"],
        )
        self.assertEqual(lock["direct_main_count"], pub["direct_dependencies_count"])
        self.assertEqual(lock["direct_dev_count"], pub["dev_dependencies_count"])

        assets = data["assets"]
        self.assertGreater(assets["total_files"], 0)
        self.assertEqual(
            assets["total_bytes"],
            sum(v["bytes"] for v in assets["by_subdir"].values()),
        )
        lottie_sizes = [item["bytes"] for item in assets["lottie_files"]]
        self.assertEqual(lottie_sizes, sorted(lottie_sizes, reverse=True))

    def test_synthetic_repo_exact_metrics_and_cli_out(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td)
            (repo / "lib" / "rearchitecture" / "features" / "alpha").mkdir(parents=True)
            (repo / "lib" / "rearchitecture" / "features" / "beta").mkdir(parents=True)
            (repo / "lib" / "l10n").mkdir(parents=True)
            (repo / "test").mkdir(parents=True)
            (repo / "integration_test" / "features").mkdir(parents=True)
            (repo / "integration_test" / "benchmarks").mkdir(parents=True)
            (repo / "tool").mkdir(parents=True)
            (repo / "assets" / "lottie").mkdir(parents=True)
            (repo / "assets" / "svg").mkdir(parents=True)

            (repo / "lib" / "main.dart").write_text("void main() {}\n// line 2\n", encoding="utf-8")
            (repo / "lib" / "rearchitecture" / "features" / "alpha" / "a.dart").write_text("class A {}\n", encoding="utf-8")
            (repo / "lib" / "rearchitecture" / "features" / "alpha" / "a.g.dart").write_text("// g\n// g2\n// g3\n", encoding="utf-8")
            (repo / "lib" / "rearchitecture" / "features" / "beta" / "b.freezed.dart").write_text("// f\n// f2\n", encoding="utf-8")
            (repo / "lib" / "l10n" / "app_localizations_en.dart").write_text("// l10n\n" * 5, encoding="utf-8")
            (repo / "test" / "a_test.dart").write_text("void main() {}\n" * 4, encoding="utf-8")
            (repo / "integration_test" / "features" / "flow_test.dart").write_text(
                "// GENERATED CODE - DO NOT MODIFY BY HAND\nvoid main() {}\n",
                encoding="utf-8",
            )
            (repo / "integration_test" / "benchmarks" / "ui_frame_timing_benchmark_test.dart").write_text(
                "void main() {}\n// hand\n// bench\n",
                encoding="utf-8",
            )
            (repo / "tool" / "gen.dart").write_text("void main() {}\n", encoding="utf-8")

            (repo / "assets" / "lottie" / "big.json").write_bytes(b"X" * 2000)
            (repo / "assets" / "lottie" / "small.json").write_bytes(b"Y" * 500)
            (repo / "assets" / "svg" / "icon.svg").write_bytes(b"<svg/>")
            (repo / "assets" / "community-nodes.json").write_bytes(b"[]")

            (repo / "pubspec.yaml").write_text(
                textwrap.dedent(
                    """\
                    name: demo
                    dependencies:
                      flutter:
                        sdk: flutter
                      foo: ^1.0.0
                      # comment inside section
                      bar:
                        git:
                          url: https://example.com/bar.git
                    dependency_overrides:
                      foo: ^1.1.0
                    dev_dependencies:
                      flutter_test:
                        sdk: flutter
                      mocktail: ^1.0.0
                    """
                ),
                encoding="utf-8",
            )
            (repo / "pubspec.lock").write_text(
                textwrap.dedent(
                    """\
                    packages:
                      bar:
                        dependency: "direct main"
                        source: git
                        version: "1.0.0"
                      flutter:
                        dependency: "direct main"
                        source: sdk
                        version: "0.0.0"
                      flutter_test:
                        dependency: "direct dev"
                        source: sdk
                        version: "0.0.0"
                      foo:
                        dependency: "direct main"
                        source: hosted
                        version: "1.1.0"
                      mocktail:
                        dependency: "direct dev"
                        source: hosted
                        version: "1.0.0"
                      meta:
                        dependency: transitive
                        source: hosted
                        version: "1.15.0"
                    """
                ),
                encoding="utf-8",
            )

            out_json = repo / "out" / "metrics.json"
            rc = codebase_metrics.main(
                [
                    "--repo-root",
                    str(repo),
                    "--skip-toolchain",
                    "--out",
                    str(out_json),
                    "--quiet",
                ]
            )
            self.assertEqual(rc, 0)
            m = json.loads(out_json.read_text(encoding="utf-8"))

            self.assertEqual(m["dart"]["scopes"]["lib"]["hand_written"], {"files": 2, "loc": 3})
            self.assertEqual(m["dart"]["scopes"]["lib"]["generated"]["files"], 3)
            self.assertEqual(m["dart"]["scopes"]["lib"]["generated"]["loc"], 10)
            self.assertEqual(m["dart"]["scopes"]["integration_test"]["hand_written"], {"files": 1, "loc": 3})
            self.assertEqual(m["dart"]["scopes"]["integration_test"]["generated"]["files"], 1)
            self.assertEqual(m["dart"]["scopes"]["integration_test"]["generated"]["loc"], 2)
            self.assertEqual(m["dart"]["rearchitecture_features"]["folder_count"], 2)

            self.assertEqual(m["dependencies"]["pubspec"]["direct_dependencies_count"], 3)
            self.assertEqual(m["dependencies"]["pubspec"]["dev_dependencies_count"], 2)
            self.assertEqual(m["dependencies"]["pubspec"]["dependency_overrides_count"], 1)
            self.assertEqual(m["dependencies"]["lockfile"]["total_packages_count"], 6)
            self.assertEqual(m["dependencies"]["lockfile"]["transitive_count"], 1)

            self.assertEqual(m["assets"]["total_files"], 4)
            self.assertEqual(m["assets"]["total_bytes"], 2508)
            self.assertEqual(m["assets"]["by_subdir"]["assets/lottie"]["bytes"], 2500)
            self.assertEqual(m["assets"]["lottie_files"][0]["name"], "big.json")

    def test_missing_app_path_returns_error(self) -> None:
        err_buf = io.StringIO()
        with contextlib.redirect_stderr(err_buf):
            rc = codebase_metrics.main(
                ["--app-path", "/nonexistent/path/s y r i u s.app", "--quiet"]
            )
        self.assertEqual(rc, 2)
        self.assertIn("does not exist", err_buf.getvalue())


class TestColdStartRunner(unittest.TestCase):
    def _create_fake_app(self, root: Path, script_body: str) -> Path:
        app = root / "s y r i u s.app"
        bin_path = run_cold_start.binary_path_for_app(app)
        bin_path.parent.mkdir(parents=True, exist_ok=True)
        bin_path.write_text(script_body, encoding="utf-8")
        bin_path.chmod(bin_path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        return app

    def test_isolated_home_cleanup_and_aggregation(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            homes_log = root / "seen_homes.txt"
            script = textwrap.dedent(
                f"""\
                #!/bin/sh
                echo "$HOME" >> "{homes_log}"
                echo '[SYRIUS_PERF] {{"type":"milestone","name":"main_start","t_us":0}}'
                echo '[SYRIUS_PERF] {{"type":"span","name":"splash_lottie_load","start_us":100000,"dur_us":320000}}'
                echo '[SYRIUS_PERF] {{"type":"milestone","name":"first_frame","t_us":250000}}'
                echo '[SYRIUS_PERF] {{"type":"milestone","name":"access_ready","t_us":1200000}}'
                exit 0
                """
            )
            app = self._create_fake_app(root, script)
            result = run_cold_start.run_cold_start_benchmark(
                root,
                mode="release",
                runs=3,
                warmup=1,
                exit_after="access_ready",
                timeout_s=10.0,
                cooldown_s=0.0,
                skip_build=True,
                app_path_override=app,
            )
            self.assertTrue(result["ok"])
            self.assertEqual(len(result["warmup_runs"]), 1)
            self.assertEqual(len(result["runs"]), 3)
            self.assertEqual(result["summary"]["successful_runs"], 3)
            self.assertEqual(result["summary"]["failed_runs"], 0)
            self.assertEqual(
                result["summary"]["milestones_ms"]["access_ready"]["median"], 1200.0
            )
            self.assertEqual(
                result["summary"]["spans_ms"]["splash_lottie_load"]["median"], 320.0
            )
            if Path("/usr/bin/time").exists():
                self.assertIsNotNone(result["summary"]["peak_rss_mb"])
                self.assertGreater(result["summary"]["peak_rss_mb"]["median"], 0.0)

            seen_homes = [line.strip() for line in homes_log.read_text().splitlines() if line.strip()]
            # 1 warmup + 3 measured = 4 unique isolated HOME directories, all cleaned up
            self.assertEqual(len(seen_homes), 4)
            self.assertEqual(len(set(seen_homes)), 4)
            for h in seen_homes:
                self.assertFalse(Path(h).exists(), f"Temp HOME was not cleaned up: {h}")

    def test_timeout_uses_sigkill_and_cleans_temp_dir(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            homes_log = root / "timeout_home.txt"
            script = textwrap.dedent(
                f"""\
                #!/bin/sh
                trap '' TERM
                echo "$HOME" > "{homes_log}"
                echo '[SYRIUS_PERF] {{"type":"milestone","name":"main_start","t_us":0}}'
                sleep 30
                """
            )
            app = self._create_fake_app(root, script)
            t0 = time.perf_counter()
            sample = run_cold_start.run_single_iteration(
                run_cold_start.binary_path_for_app(app),
                run_label="timeout_test",
                run_index=1,
                is_warmup=False,
                timeout_s=0.4,
                exit_after="access_ready",
                tmp_base=root,
            )
            elapsed = time.perf_counter() - t0
            self.assertTrue(sample["timed_out"])
            self.assertFalse(sample["ok"])
            self.assertLess(elapsed, 5.0)
            if homes_log.is_file():
                seen = Path(homes_log.read_text().strip())
                self.assertFalse(seen.exists())


class TestCompareBaseline(unittest.TestCase):
    def test_baseline_only_scorecard(self) -> None:
        base0 = _make_sample_snapshot()
        md = compare_baseline.render_report(base0)
        self.assertIn("# Syrius Performance & Codebase Baseline Scorecard", md)
        self.assertIn("## Performance Delta Table", md)
        self.assertIn("| Metric | Baseline | Goal (-50%) |", md)
        self.assertIn("## Codebase Trimming Table", md)
        self.assertIn("| Metric | Baseline |", md)
        self.assertIn("Target <= 1,300.0 ms", md)
        self.assertIn("153,809", md)
        self.assertIn("### Cold-Start Spans & Milestones Breakdown", md)
        self.assertIn("#### Process Wall-Clock & Memory", md)
        self.assertIn("### RPC Scenarios Breakdown (S1 / S2 / S3)", md)
        self.assertIn("### Profile UI Frame Timings (`--profile` macOS)", md)
        self.assertIn("### UI Micro-Benchmarks Breakdown", md)
        self.assertIn("### Logger & Lottie Decode Micro-Benchmarks", md)
        self.assertIn("### Lottie Assets Size Breakdown", md)
        self.assertIn("## How to Reproduce", md)
        self.assertIn("flutter drive -d macos --profile", md)
        self.assertNotIn("| — |", md)
        self.assertNotIn("N/A", md)

    def test_three_way_comparison_deltas_and_goal_status(self) -> None:
        baseline = _make_sample_snapshot(commit="6f8a7d227")
        pr_base = _make_sample_snapshot(
            commit="111111111",
            branch="perf/syrius-speedup-and-trim",
            access_ready_med=1800.0,
            s1_n5_rpcs=20,
            lib_hand_loc=148000,
            assets_mb=12.0,
            logger_lps=4000.0,
        )
        pr_head = _make_sample_snapshot(
            commit="222222222",
            branch="perf/syrius-speedup-and-trim",
            access_ready_med=1170.0,  # -55.0% vs baseline -> Met
            s1_n5_rpcs=11,  # -64.5% vs baseline -> Met
            s3_locked_rpm=0.0,  # -100% -> Met
            lib_hand_loc=138000,
            direct_deps=61,
            assets_mb=2.5,
            bundle_mib=175.0,
            logger_ms=80.0,
            logger_lps=12500.0,  # +1400% -> Met
        )
        md = compare_baseline.render_report(baseline, base=pr_base, head=pr_head)
        self.assertIn("# Syrius Performance & Codebase Comparison Report", md)
        self.assertIn("| Metric | Baseline | PR Base | This PR | PR Delta | Cumulative vs. Baseline | Goal (-50%) |", md)
        self.assertIn("-55.0%", md)
        self.assertIn("✅ Met (-55.0%)", md)
        self.assertIn("✅ Met (-64.5%)", md)
        self.assertIn("| RPC S1 (N=5): Total RPC Calls (incl. 5s sweep) | 31 | 20 | 11 | -45.0% | -64.5% | ✅ Met (-64.5%) |", md)
        self.assertIn("| RPC S1 (N=5): Duplicate RPC Calls (incl. 5s sweep) | 7 |", md)
        self.assertIn("| RPC S1 (N=10): Total RPC Calls (incl. 5s sweep) | 51 |", md)
        self.assertIn("✅ Met (-100.0%)", md)
        self.assertIn("-10,000 (-6.8%)", md)
        self.assertIn("-15,809 (-10.3%)", md)

    def test_compare_baseline_cli_writes_markdown(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            p0 = root / "baseline.json"
            p1 = root / "head.json"
            out = root / "report.md"
            p0.write_text(json.dumps(_make_sample_snapshot()), encoding="utf-8")
            p1.write_text(
                json.dumps(_make_sample_snapshot(access_ready_med=1250.0, lib_hand_loc=140000)),
                encoding="utf-8",
            )
            rc = compare_baseline.main(
                ["--baseline", str(p0), "--head", str(p1), "--out", str(out), "--quiet"]
            )
            self.assertEqual(rc, 0)
            rendered = out.read_text(encoding="utf-8")
            self.assertIn("✅ Met (-51.9%)", rendered)
            self.assertIn("-13,809 (-9.0%)", rendered)


class TestRunAllOrchestrator(unittest.TestCase):
    def test_profile_ui_suite_uses_flutter_drive(self) -> None:
        suites = {name: (cmd, is_profile) for name, cmd, is_profile in run_all.DART_BENCHMARK_SUITES}
        self.assertIn("ui_frame_timing", suites)
        cmd, is_profile = suites["ui_frame_timing"]
        self.assertTrue(is_profile)
        self.assertEqual(
            cmd,
            [
                "flutter",
                "drive",
                "-d",
                "macos",
                "--profile",
                "--driver=integration_test/benchmarks/driver.dart",
                "--target=integration_test/benchmarks/ui_frame_timing_benchmark_test.dart",
            ],
        )

    def test_run_dart_benchmark_suite_parses_flutter_drive_output(self) -> None:
        sample = _make_sample_snapshot()
        frame_payload = sample["benchmarks"]["ui_frame_timing"]["data"]
        payload_json = json.dumps(frame_payload)

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            fake_drive = root / "fake_drive.py"
            line_app = f"flutter: [BENCH_JSON] {payload_json}"
            line_host = f"[BENCH_JSON] {payload_json}"
            fake_drive.write_text(
                textwrap.dedent(
                    f"""\
                    #!/usr/bin/env python3
                    print("Running Xcode build for macOS (profile)...")
                    print({line_app!r})
                    print({line_host!r})
                    print("All tests passed.")
                    """
                ),
                encoding="utf-8",
            )
            res = run_all.run_dart_benchmark_suite(
                root,
                suite_key="ui_frame_timing",
                command=[sys.executable, str(fake_drive)],
                timeout_s=10.0,
            )
            self.assertEqual(res["status"], "ok")
            self.assertEqual(res["parse_errors"], 0)
            self.assertEqual(res["data"]["suite"], "ui_frame_timing")
            self.assertIn("dashboard_idle_120", res["data"]["scenarios"])
            self.assertIn("pointer_burst_500", res["data"]["scenarios"])
            self.assertIn("dashboard_scroll_200", res["data"]["scenarios"])

    def test_run_all_writes_unified_json_and_markdown(self) -> None:
        sample = _make_sample_snapshot()

        def fake_dart_suite(repo_root, *, suite_key, command, timeout_s=300.0, verbose=False):
            return {
                "suite": suite_key,
                "status": "ok",
                "command": list(command),
                "returncode": 0,
                "timed_out": False,
                "duration_s": 0.5,
                "record_count": 1,
                "parse_errors": 0,
                "data": sample["benchmarks"][suite_key]["data"],
                "records": [sample["benchmarks"][suite_key]["data"]],
            }

        with tempfile.TemporaryDirectory() as td:
            out_json = Path(td) / "baseline.json"
            out_md = Path(td) / "baseline.md"
            with (
                mock.patch.object(
                    run_all,
                    "run_cold_start_benchmark",
                    return_value={**sample["cold_start"], "ok": True},
                ),
                mock.patch.object(
                    run_all,
                    "collect_codebase_metrics",
                    return_value={
                        **sample["codebase_metrics"],
                        "environment": sample["environment"],
                    },
                ),
                mock.patch.object(
                    run_all, "run_dart_benchmark_suite", side_effect=fake_dart_suite
                ),
            ):
                rc = run_all.main(
                    [
                        "--out",
                        str(out_json),
                        "--markdown-out",
                        str(out_md),
                        "--skip-profile-ui",
                    ]
                )

            self.assertEqual(rc, 0)
            written = json.loads(out_json.read_text(encoding="utf-8"))
            self.assertTrue(written["ok"])
            self.assertEqual(written["benchmarks"]["rpc"]["status"], "ok")
            self.assertEqual(written["benchmarks"]["ui_micro"]["status"], "ok")
            self.assertEqual(written["benchmarks"]["io_and_assets"]["status"], "ok")
            self.assertEqual(written["benchmarks"]["ui_frame_timing"]["status"], "skipped")

            md_text = out_md.read_text(encoding="utf-8")
            self.assertIn("## Performance Delta Table", md_text)
            self.assertIn("## Codebase Trimming Table", md_text)


if __name__ == "__main__":
    unittest.main()
