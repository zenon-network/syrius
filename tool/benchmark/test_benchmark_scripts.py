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
    intro_wait_med: float = 1867.0,
    lock_ready_med: float = 2640.0,
    first_frame_med: float = 420.0,
    splash_lottie_med: float = 650.0,
    splash_init_med: float = 480.0,
    wall_med: float = 2800.0,
    rss_med: float = 240.0,
    footprint_med: float = 1600.0,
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
    s2_dups: int = 9,
    s2_wall: float = 240.0,
    s3_unlocked_rpm: float = 8.0,
    s3_locked_rpm: float = 6.0,
    s3_htlc_qpm: float = 24.0,
    pointer_cpu_ms: float = 42.0,
    pointer_events: int = 540,
    timer_recreations: int = 540,
    idle_frames: int = 120,
    idle_build_p95: float = 6.4,
    logger_ms: float = 1200.0,
    logger_lps: float = 833.0,
    splash_decode_ms: float = 620.0,
    welcome_decode_ms: float = 112.0,
) -> dict:
    net_access_med = round(max(0.0, access_ready_med - intro_wait_med), 3)
    net_access_p95 = round(max(0.0, access_ready_p95 - intro_wait_med), 3)
    net_lock_med = round(max(0.0, lock_ready_med - intro_wait_med), 3)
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
                "scopes_excluding_benchmarks": {
                    "tool": {"files": 1, "loc": 119},
                    "integration_test": {"files": 38, "loc": 4529},
                },
                "pre_pr_develop_reference": codebase_metrics.PRE_PR_DEVELOP_REFERENCE,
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
            "config": {"mode": "release", "exit_after": "access_ready", "runs": 7, "warmup": 1, "seed_returning_user": False},
            "bundle_size_mib": bundle_mib,
            "summary": {
                "successful_runs": 7,
                "failed_runs": 0,
                "wall_clock_ms": {"n": 7, "median": wall_med, "p95": wall_med + 100, "min": wall_med - 50, "max": wall_med + 150, "mean": wall_med},
                "net_cold_start_ms": {"n": 7, "median": net_access_med, "p95": net_access_p95, "min": max(0.0, net_access_med - 50), "max": net_access_p95 + 20, "mean": net_access_med},
                "peak_rss_mib": {"n": 7, "median": rss_med, "p95": rss_med + 10, "min": rss_med - 5, "max": rss_med + 12, "mean": rss_med},
                "peak_memory_footprint_mib": {"n": 7, "median": footprint_med, "p95": footprint_med + 20, "min": footprint_med - 10, "max": footprint_med + 25, "mean": footprint_med},
                "milestones_ms": {
                    "main_start": {"n": 7, "median": 0.0, "p95": 0.0, "min": 0.0, "max": 0.0, "mean": 0.0},
                    "run_app": {"n": 7, "median": 180.0, "p95": 200.0, "min": 170.0, "max": 205.0, "mean": 182.0},
                    "first_frame": {"n": 7, "median": first_frame_med, "p95": first_frame_med + 30, "min": first_frame_med - 10, "max": first_frame_med + 40, "mean": first_frame_med},
                    "access_ready": {"n": 7, "median": access_ready_med, "p95": access_ready_p95, "min": access_ready_med - 50, "max": access_ready_p95 + 20, "mean": access_ready_med},
                },
                "spans_ms": {
                    "splash_lottie_load": {"n": 7, "median": splash_lottie_med, "p95": splash_lottie_med + 40, "min": splash_lottie_med - 20, "max": splash_lottie_med + 50, "mean": splash_lottie_med},
                    "splash_intro_wait": {"n": 7, "median": intro_wait_med, "p95": intro_wait_med + 5, "min": intro_wait_med - 2, "max": intro_wait_med + 8, "mean": intro_wait_med},
                    "splash_init_app": {"n": 7, "median": splash_init_med, "p95": splash_init_med + 30, "min": splash_init_med - 15, "max": splash_init_med + 40, "mean": splash_init_med},
                },
                "derived_ms": {
                    "main_to_first_frame": {"n": 7, "median": first_frame_med, "p95": first_frame_med + 30, "min": first_frame_med - 10, "max": first_frame_med + 40, "mean": first_frame_med},
                    "main_to_access_ready": {"n": 7, "median": access_ready_med, "p95": access_ready_p95, "min": access_ready_med - 50, "max": access_ready_p95 + 20, "mean": access_ready_med},
                    "net_main_to_access_ready": {"n": 7, "median": net_access_med, "p95": net_access_p95, "min": max(0.0, net_access_med - 50), "max": net_access_p95 + 20, "mean": net_access_med},
                    "net_cold_start_ms": {"n": 7, "median": net_access_med, "p95": net_access_p95, "min": max(0.0, net_access_med - 50), "max": net_access_p95 + 20, "mean": net_access_med},
                },
            },
            "runs": [],
        },
        "cold_start_returning_user": {
            "config": {"mode": "release", "exit_after": "lock_ready", "runs": 7, "warmup": 1, "seed_returning_user": True},
            "bundle_size_mib": bundle_mib,
            "summary": {
                "successful_runs": 7,
                "failed_runs": 0,
                "wall_clock_ms": {"n": 7, "median": wall_med + 40, "p95": wall_med + 120, "min": wall_med - 20, "max": wall_med + 160, "mean": wall_med + 40},
                "net_cold_start_ms": {"n": 7, "median": net_lock_med, "p95": net_lock_med + 40, "min": max(0.0, net_lock_med - 30), "max": net_lock_med + 60, "mean": net_lock_med},
                "peak_rss_mib": {"n": 7, "median": rss_med + 5, "p95": rss_med + 12, "min": rss_med, "max": rss_med + 15, "mean": rss_med + 5},
                "peak_memory_footprint_mib": {"n": 7, "median": footprint_med + 10, "p95": footprint_med + 25, "min": footprint_med, "max": footprint_med + 30, "mean": footprint_med + 10},
                "milestones_ms": {
                    "main_start": {"n": 7, "median": 0.0, "p95": 0.0, "min": 0.0, "max": 0.0, "mean": 0.0},
                    "lock_ready": {"n": 7, "median": lock_ready_med, "p95": lock_ready_med + 40, "min": lock_ready_med - 30, "max": lock_ready_med + 60, "mean": lock_ready_med},
                },
                "spans_ms": {
                    "splash_lottie_load": {"n": 7, "median": splash_lottie_med, "p95": splash_lottie_med + 40, "min": splash_lottie_med - 20, "max": splash_lottie_med + 50, "mean": splash_lottie_med},
                    "splash_intro_wait": {"n": 7, "median": intro_wait_med, "p95": intro_wait_med + 5, "min": intro_wait_med - 2, "max": intro_wait_med + 8, "mean": intro_wait_med},
                },
                "derived_ms": {
                    "main_to_lock_ready": {"n": 7, "median": lock_ready_med, "p95": lock_ready_med + 40, "min": lock_ready_med - 30, "max": lock_ready_med + 60, "mean": lock_ready_med},
                    "net_main_to_lock_ready": {"n": 7, "median": net_lock_med, "p95": net_lock_med + 40, "min": max(0.0, net_lock_med - 30), "max": net_lock_med + 60, "mean": net_lock_med},
                    "net_cold_start_ms": {"n": 7, "median": net_lock_med, "p95": net_lock_med + 40, "min": max(0.0, net_lock_med - 30), "max": net_lock_med + 60, "mean": net_lock_med},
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
                            "immediate_sim_ms": {"n": 10, "min": 115, "median": 120, "p95": 130, "max": 132, "mean": 121},
                            "post_5s_sweep_total_rpc_count": 15,
                            "post_5s_sweep_duplicate_rpc_count": 2,
                        },
                        "n5": {
                            "immediate_rpc_count": s1_n5_rpcs - 5,
                            "immediate_duplicate_rpc_count": max(0, s1_n5_dups - 5),
                            "immediate_sim_ms": {"n": 10, "min": s1_n5_wall - 10, "median": s1_n5_wall, "p95": s1_n5_wall + 15, "max": s1_n5_wall + 20, "mean": s1_n5_wall},
                            "post_5s_sweep_total_rpc_count": s1_n5_rpcs,
                            "post_5s_sweep_duplicate_rpc_count": s1_n5_dups,
                        },
                        "n10": {
                            "immediate_rpc_count": 41,
                            "immediate_duplicate_rpc_count": 3,
                            "immediate_sim_ms": {"n": 10, "min": 350, "median": 370, "p95": 395, "max": 400, "mean": 372},
                            "post_5s_sweep_total_rpc_count": 51,
                            "post_5s_sweep_duplicate_rpc_count": 13,
                        },
                    },
                    "s2_address_switch_and_tab_roundtrip": {
                        "address_switch_rpc_count": 12,
                        "tab_roundtrip_rpc_count": s2_rpcs - 12,
                        "total_rpc_count": s2_rpcs,
                        "total_duplicate_rpc_count": s2_dups,
                        "total_sim_ms": {"n": 10, "min": s2_wall - 10, "median": s2_wall, "p95": s2_wall + 20, "max": s2_wall + 25, "mean": s2_wall},
                    },
                    "s3_background_idle_poll_budget": {
                        "unlocked_rpcs_per_min": s3_unlocked_rpm,
                        "locked_rpcs_per_min": s3_locked_rpm,
                        "htlc_sync_repo_reads_per_min_unlocked": s3_htlc_qpm,
                        "htlc_sync_repo_reads_per_min_locked": s3_htlc_qpm,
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
                        "total_lottie_load_median_ms": splash_decode_ms + welcome_decode_ms,
                        "assets": [
                            {
                                "path": "assets/lottie/ic_anim_splash.json",
                                "size_bytes": 9987754,
                                "embedded_image_count": 56,
                                "json_decode_ms": {"n": 5, "min": 11, "median": 12, "p95": 15, "max": 17, "mean": 13},
                                "lottie_parse_ms": {"n": 5, "min": 20, "median": 23, "p95": 28, "max": 29, "mean": 24},
                                "lottie_load_ms": {"n": 5, "min": splash_decode_ms - 10, "median": splash_decode_ms, "p95": splash_decode_ms + 15, "max": splash_decode_ms + 20, "mean": splash_decode_ms},
                                "total_ms": {"n": 5, "min": splash_decode_ms - 10, "median": splash_decode_ms, "p95": splash_decode_ms + 15, "max": splash_decode_ms + 20, "mean": splash_decode_ms},
                            },
                            {
                                "path": "assets/lottie/ic_anim_welcome.json",
                                "size_bytes": 17861056,
                                "embedded_image_count": 0,
                                "json_decode_ms": {"n": 5, "min": 35, "median": 40, "p95": 44, "max": 45, "mean": 40},
                                "lottie_parse_ms": {"n": 5, "min": 90, "median": 94, "p95": 98, "max": 99, "mean": 94},
                                "lottie_load_ms": {"n": 5, "min": welcome_decode_ms - 10, "median": welcome_decode_ms, "p95": welcome_decode_ms + 15, "max": welcome_decode_ms + 20, "mean": welcome_decode_ms},
                                "total_ms": {"n": 5, "min": welcome_decode_ms - 10, "median": welcome_decode_ms, "p95": welcome_decode_ms + 15, "max": welcome_decode_ms + 20, "mean": welcome_decode_ms},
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
                        "dashboard_idle_2s": {
                            "frame_count": idle_frames,
                            "window_ms": 2000,
                            "spontaneous_fps": round(idle_frames / 2.0, 2),
                            "build_ms": {"n": idle_frames, "min": 1.1, "median": 3.2, "p95": idle_build_p95, "max": 9.8, "mean": 3.5},
                            "raster_ms": {"n": idle_frames, "min": 1.5, "median": 4.0, "p95": 7.1, "max": 11.2, "mean": 4.3},
                            "total_ms": {"n": idle_frames, "min": 2.6, "median": 7.2, "p95": 13.5, "max": 19.0, "mean": 7.8},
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
        self.assertEqual(parsed["peak_rss_mib"], 256.0)
        self.assertNotIn("peak_rss_mb", parsed)
        self.assertEqual(parsed["peak_memory_footprint_bytes"], 209715200)
        self.assertEqual(parsed["peak_memory_footprint_mib"], 200.0)
        self.assertNotIn("peak_memory_footprint_mb", parsed)
        self.assertEqual(parsed["page_reclaims"], 512)
        self.assertEqual(parsed["page_faults"], 4)

    def test_parse_syrius_perf_lines(self) -> None:
        stdout = textwrap.dedent(
            """\
            [SYRIUS_PERF] {"type":"milestone","name":"main_start","t_us":0}
            flutter: [SYRIUS_PERF] {"type":"span","name":"binding_init","start_us":100,"dur_us":15000}
            [SYRIUS_PERF] {"type":"span","name":"splash_lottie_load","start_us":200000,"dur_us":650000}
            [SYRIUS_PERF] {"type":"span","name":"splash_intro_wait","start_us":850000,"dur_us":1867000}
            [SYRIUS_PERF] {"type":"span","name":"splash_init_app","start_us":2717000,"dur_us":420000}
            [SYRIUS_PERF] {"type":"milestone","name":"run_app","t_us":180000}
            [SYRIUS_PERF] {"type":"milestone","name":"first_frame","t_us":420000}
            [SYRIUS_PERF] {"type":"milestone","name":"access_ready","t_us":2600000}
            [SYRIUS_PERF] not-valid-json
            unrelated log line
            """
        )
        parsed = bench_utils.parse_syrius_perf_lines(stdout)
        self.assertEqual(parsed["event_count"], 8)
        self.assertEqual(parsed["parse_errors"], 1)
        self.assertEqual(parsed["milestones_ms"]["main_start"], 0.0)
        self.assertEqual(parsed["milestones_ms"]["run_app"], 180.0)
        self.assertEqual(parsed["milestones_ms"]["first_frame"], 420.0)
        self.assertEqual(parsed["milestones_ms"]["access_ready"], 2600.0)
        self.assertEqual(parsed["spans_ms"]["binding_init"], 15.0)
        self.assertEqual(parsed["spans_ms"]["splash_lottie_load"], 650.0)
        self.assertEqual(parsed["spans_ms"]["splash_intro_wait"], 1867.0)
        self.assertEqual(parsed["spans_ms"]["splash_init_app"], 420.0)
        self.assertEqual(parsed["derived_ms"]["main_to_access_ready"], 2600.0)
        self.assertEqual(parsed["derived_ms"]["net_main_to_access_ready"], 733.0)
        self.assertEqual(parsed["derived_ms"]["net_cold_start_ms"], 733.0)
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

            bundle = bench_utils.measure_macos_app_bundle(app, repo_root=Path(td))
            self.assertTrue(bundle["exists"])
            self.assertEqual(bundle["path"], "s y r i u s.app")
            self.assertFalse(bundle["path"].startswith("/"))
            self.assertFalse(bundle["flutter_assets"]["path"].startswith("/"))
            self.assertEqual(bundle["file_count"], 4)
            self.assertEqual(bundle["total_bytes"], 175_000)
            self.assertEqual(bundle["flutter_assets"]["bytes"], 125_000)
            self.assertEqual(bundle["flutter_assets"]["file_count"], 3)
            self.assertTrue(bundle["flutter_vector_icons_fonts"]["present"])
            self.assertEqual(bundle["flutter_vector_icons_fonts"]["file_count"], 2)
            self.assertEqual(bundle["flutter_vector_icons_fonts"]["bytes"], 120_000)

    def test_encode_hive_frame_and_seed_returning_user_home(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            wallet_path = run_cold_start.seed_synthetic_returning_user_home(home)
            self.assertTrue(wallet_path.is_file())
            keystore = json.loads(wallet_path.read_text(encoding="utf-8"))
            self.assertEqual(keystore["walletType"], "keyStore")
            self.assertTrue(keystore["crypto"]["cipherData"].startswith("0x"))
            ks_box = home / "Library" / "znn" / "syrius" / "key_store_box.hive"
            prefs_box = home / "Library" / "znn" / "syrius" / "shared_prefs_box.hive"
            self.assertTrue(ks_box.is_file())
            self.assertTrue(prefs_box.is_file())
            self.assertIn(str(wallet_path).encode("utf-8"), ks_box.read_bytes())
            self.assertIn(b"selected_node_key", prefs_box.read_bytes())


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
                echo "$HOME|$CFFIXED_USER_HOME" >> "{homes_log}"
                echo '[SYRIUS_PERF] {{"type":"milestone","name":"main_start","t_us":0}}'
                echo '[SYRIUS_PERF] {{"type":"span","name":"splash_lottie_load","start_us":100000,"dur_us":320000}}'
                echo '[SYRIUS_PERF] {{"type":"span","name":"splash_intro_wait","start_us":420000,"dur_us":500000}}'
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
            self.assertFalse(result["config"]["app_path"].startswith("/"))
            self.assertFalse(result["config"]["binary_path"].startswith("/"))
            self.assertEqual(len(result["warmup_runs"]), 1)
            self.assertEqual(len(result["runs"]), 3)
            self.assertEqual(result["summary"]["successful_runs"], 3)
            self.assertEqual(result["summary"]["failed_runs"], 0)
            self.assertEqual(
                result["summary"]["milestones_ms"]["access_ready"]["median"], 1200.0
            )
            self.assertEqual(
                result["summary"]["net_cold_start_ms"]["median"], 700.0
            )
            self.assertEqual(
                result["summary"]["spans_ms"]["splash_lottie_load"]["median"], 320.0
            )
            if (
                sys.platform == "darwin" or sys.platform.startswith("linux")
            ) and Path("/usr/bin/time").exists():
                self.assertIsNotNone(result["summary"]["peak_rss_mib"])
                self.assertGreater(result["summary"]["peak_rss_mib"]["median"], 0.0)

            seen_pairs = [
                line.strip().split("|")
                for line in homes_log.read_text().splitlines()
                if line.strip()
            ]
            # 1 warmup + 3 measured = 4 unique isolated HOME/CFFIXED_USER_HOME directories, all cleaned up
            self.assertEqual(len(seen_pairs), 4)
            seen_homes = [p[0] for p in seen_pairs]
            for h, cf_home in seen_pairs:
                self.assertEqual(h, cf_home)
                self.assertFalse(Path(h).exists(), f"Temp HOME was not cleaned up: {h}")
            self.assertEqual(len(set(seen_homes)), 4)

    def test_missing_target_milestone_marks_run_not_ok(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            script = textwrap.dedent(
                """\
                #!/bin/sh
                echo '[SYRIUS_PERF] {"type":"milestone","name":"main_start","t_us":0}'
                exit 0
                """
            )
            app = self._create_fake_app(root, script)
            sample = run_cold_start.run_single_iteration(
                run_cold_start.binary_path_for_app(app),
                run_label="missing_milestone",
                run_index=1,
                is_warmup=False,
                timeout_s=5.0,
                exit_after="access_ready",
                tmp_base=root,
            )
            self.assertFalse(sample["target_milestone_seen"])
            self.assertFalse(sample["ok"])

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

    def test_build_time_wrapper_command_selects_platform_flag(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            fake_time = Path(td) / "time"
            fake_time.write_text("#!/bin/sh\n")
            binary = Path(td) / "syrius"

            self.assertEqual(
                run_cold_start.build_time_wrapper_command(
                    binary,
                    time_binary=str(fake_time),
                    platform_name="darwin",
                ),
                [str(fake_time), "-l", str(binary)],
            )
            self.assertEqual(
                run_cold_start.build_time_wrapper_command(
                    binary,
                    time_binary=str(fake_time),
                    platform_name="linux",
                ),
                [str(fake_time), "-v", str(binary)],
            )
            self.assertEqual(
                run_cold_start.build_time_wrapper_command(
                    binary,
                    time_binary=str(fake_time),
                    platform_name="win32",
                ),
                [str(binary)],
            )
            self.assertEqual(
                run_cold_start.build_time_wrapper_command(
                    binary,
                    time_binary=str(Path(td) / "missing_time"),
                    platform_name="darwin",
                ),
                [str(binary)],
            )


class TestCompareBaseline(unittest.TestCase):
    def test_integer_goal_targets_match_met_predicate(self) -> None:
        # Lower-is-better: floor(baseline * 0.5) must satisfy ✅ Met, target+1 must not.
        for baseline in range(2, 101):
            label = compare_baseline.format_goal_status(
                float(baseline), None, unit="int", decimals=0, goal_pct=-50.0
            )
            target_int = int(label.replace("Target <= ", "").replace(",", ""))
            self.assertTrue(
                compare_baseline.format_goal_status(
                    float(baseline), float(target_int), unit="int", decimals=0, goal_pct=-50.0
                ).startswith("✅ Met"),
                f"Expected target {target_int} to meet -50% for baseline {baseline}",
            )
            self.assertFalse(
                compare_baseline.format_goal_status(
                    float(baseline), float(target_int + 1), unit="int", decimals=0, goal_pct=-50.0
                ).startswith("✅ Met"),
                f"Expected {target_int + 1} NOT to meet -50% for baseline {baseline}",
            )
        # Higher-is-better: ceil(baseline * 2) must satisfy ✅ Met.
        label_hi = compare_baseline.format_goal_status(
            2152.4, None, higher_is_better=True, unit="lines/s", decimals=0, goal_pct=-50.0
        )
        self.assertEqual(label_hi, "Target >= 4,305 lines/s")

    def test_baseline_only_scorecard(self) -> None:
        base0 = _make_sample_snapshot()
        md = compare_baseline.render_report(base0)
        self.assertIn("# Syrius Performance & Codebase Baseline Scorecard", md)
        self.assertIn("## Performance Delta Table", md)
        self.assertIn("| Metric | Baseline | Goal (-50%) |", md)
        self.assertIn("## Codebase Trimming Table", md)
        self.assertIn("| Metric | Baseline |", md)
        # Net cold start: 2600 - 1867 = 733.0 ms -> Target <= 366.5 ms
        self.assertIn("Net `main_start` → `access_ready` excl. intro wait (median) | 733.0 ms | Target <= 366.5 ms", md)
        # Gross cold start is tracked (no reg.)
        self.assertIn("Gross `main_start` → `access_ready` incl. intro wait (median) | 2,600.0 ms | Track (no reg.)", md)
        # Peak Memory Footprint headline with -50% goal
        self.assertIn("Peak Memory Footprint (median) | 1,600.0 MiB | Target <= 800.0 MiB", md)
        # Returning-user lock_ready net cold start
        self.assertIn("Net `main_start` → `lock_ready` excl. intro wait (median) | 773.0 ms | Target <= 386.5 ms", md)
        # Integer target floor: 31 -> Target <= 15 (not 16)
        self.assertIn("| RPC S1 (N=5): Total RPC Calls (incl. 5s sweep) | 31 | Target <= 15 |", md)
        # Honest RPC simulated latency + S2 duplicate RPC goal
        self.assertIn("Simulated latency @ 20 ms/RPC", md)
        self.assertIn("| RPC S2: Address Switch & Tab Round-Trip Duplicate RPCs | 9 | Target <= 4 |", md)
        # HTLC sync repo reads relabel
        self.assertIn("Idle HTLC Sync Repo Reads/min (Unlocked, 0 swaps)", md)
        self.assertNotIn("SQLCipher Queries/min", md)
        # Idle frames tracked (not a -50% goal under test binding)
        self.assertIn("Idle Dashboard Frames (2s, test binding) | 120 | Track (no reg.)", md)
        self.assertIn("Test-binding ambient animation gating", md)
        # Pre-PR develop reference & Methodology section
        self.assertIn("153,809", md)
        self.assertIn("develop@6f8a7d227", md)
        self.assertIn("### Cold-Start Spans & Milestones Breakdown (First-Run)", md)
        self.assertIn("### Cold-Start Spans & Milestones Breakdown (Returning-User `lock_ready`)", md)
        self.assertIn("#### Process Wall-Clock & Memory", md)
        self.assertIn("### RPC Scenarios Breakdown (S1 / S2 / S3)", md)
        self.assertIn("### Profile UI Frame Timings (`--profile` macOS)", md)
        self.assertIn("60 Hz reference frame budget", md)
        self.assertIn("### UI Micro-Benchmarks Breakdown", md)
        self.assertIn("### Logger & Lottie Decode Micro-Benchmarks", md)
        self.assertIn("### Lottie Assets Size Breakdown", md)
        self.assertIn("## Methodology & Limitations", md)
        self.assertIn("CFFIXED_USER_HOME", md)
        self.assertIn("## How to Reproduce", md)
        self.assertIn("flutter drive -d macos --profile", md)
        self.assertNotIn("| — |", md)
        self.assertNotIn("N/A", md)

    def test_missing_splash_intro_wait_defaults_net_cold_start_to_gross(self) -> None:
        raw = "\n".join(
            [
                '[SYRIUS_PERF] {"type":"milestone","name":"main_start","t_us":0}',
                '[SYRIUS_PERF] {"type":"milestone","name":"access_ready","t_us":220000}',
            ]
        )
        parsed = bench_utils.parse_syrius_perf_lines(raw)
        self.assertAlmostEqual(parsed["derived_ms"]["main_to_access_ready"], 220.0)
        self.assertAlmostEqual(parsed["derived_ms"]["net_main_to_access_ready"], 220.0)
        self.assertAlmostEqual(parsed["derived_ms"]["net_cold_start_ms"], 220.0)

        baseline = _make_sample_snapshot(commit="6f8a7d227")
        head = _make_sample_snapshot(commit="333333333", access_ready_med=220.0)
        # Simulate Stage 2+ where splash_intro_wait is removed completely.
        head["cold_start"]["summary"]["spans_ms"].pop("splash_intro_wait", None)
        head["cold_start"]["summary"]["derived_ms"].pop("net_main_to_access_ready", None)
        head["cold_start"]["summary"]["derived_ms"].pop("net_cold_start_ms", None)
        head["cold_start"]["summary"].pop("net_cold_start_ms", None)
        md = compare_baseline.render_report(baseline, base=baseline, head=head)
        self.assertIn(
            "Net `main_start` → `access_ready` excl. intro wait (median) | 733.0 ms | 733.0 ms | 220.0 ms |",
            md,
        )

    def test_three_way_comparison_deltas_and_goal_status(self) -> None:
        baseline = _make_sample_snapshot(commit="6f8a7d227")
        pr_base = _make_sample_snapshot(
            commit="111111111",
            branch="perf/syrius-speedup-and-trim",
            access_ready_med=2367.0,  # net = 500.0
            s1_n5_rpcs=20,
            lib_hand_loc=148000,
            assets_mb=12.0,
            logger_lps=4000.0,
        )
        pr_head = _make_sample_snapshot(
            commit="222222222",
            branch="perf/syrius-speedup-and-trim",
            access_ready_med=2196.85,  # net = 329.85 -> -55.0% vs 733.0 -> Met
            footprint_med=700.0,  # -56.2% vs 1600.0 -> Met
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
        self.assertIn("✅ Met (-56.2%)", md)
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
                json.dumps(_make_sample_snapshot(access_ready_med=2219.5, lib_hand_loc=140000)),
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
            self.assertNotIn("records", res)
            self.assertEqual(res["data"]["suite"], "ui_frame_timing")
            self.assertIn("dashboard_idle_2s", res["data"]["scenarios"])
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
            }

        def fake_cold_start(repo_root, **kwargs):
            if kwargs.get("seed_returning_user"):
                return {**sample["cold_start_returning_user"], "ok": True, "bundle": {"exists": True}}
            return {**sample["cold_start"], "ok": True, "bundle": {"exists": True}}

        with tempfile.TemporaryDirectory() as td:
            out_json = Path(td) / "baseline.json"
            out_md = Path(td) / "baseline.md"
            with (
                mock.patch.object(
                    run_all,
                    "run_cold_start_benchmark",
                    side_effect=fake_cold_start,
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
            self.assertNotIn("environment", written["codebase_metrics"])
            self.assertNotIn("bundle", written["cold_start"])
            self.assertNotIn("bundle", written["cold_start_returning_user"])
            self.assertEqual(written["benchmarks"]["rpc"]["status"], "ok")
            self.assertNotIn("records", written["benchmarks"]["rpc"])
            self.assertEqual(written["benchmarks"]["ui_micro"]["status"], "ok")
            self.assertEqual(written["benchmarks"]["io_and_assets"]["status"], "ok")
            self.assertEqual(written["benchmarks"]["ui_frame_timing"]["status"], "skipped")

            md_text = out_md.read_text(encoding="utf-8")
            self.assertIn("## Performance Delta Table", md_text)
            self.assertIn("## Codebase Trimming Table", md_text)
            self.assertIn("## Methodology & Limitations", md_text)

    def test_compare_baseline_matches_json_to_dotlottie_by_stem(self) -> None:
        baseline = _make_sample_snapshot(welcome_decode_ms=103.5)
        head = _make_sample_snapshot(commit="abc1234", branch="stage5a", welcome_decode_ms=34.0)
        head["codebase_metrics"]["assets"]["lottie_files"] = [
            {
                "name": "ic_anim_welcome.lottie",
                "bytes": 566888,
                "mb": 0.567,
                "mib": 0.541,
            }
        ]
        head["benchmarks"]["io_and_assets"]["data"]["lottie_decode"]["assets"][1] = {
            "path": "assets/lottie/ic_anim_welcome.lottie",
            "size_bytes": 566888,
            "embedded_image_count": 0,
            "json_decode_ms": None,
            "lottie_parse_ms": {"n": 5, "min": 30, "median": 33, "p95": 35, "max": 36, "mean": 33},
            "lottie_load_ms": {"n": 5, "min": 32, "median": 34.0, "p95": 36, "max": 37, "mean": 34},
            "total_ms": {"n": 5, "min": 32, "median": 34.0, "p95": 36, "max": 37, "mean": 34},
        }
        md = compare_baseline.render_report(baseline, head=head)
        self.assertIn("`ic_anim_welcome.json` → `.lottie`", md)
        self.assertIn("34.0 ms", md)
        self.assertIn("-96.8%", md)
        self.assertIn("680px Retina raster resampling", md)

    def test_pair_lottie_entries_prefers_exact_before_stem(self) -> None:
        m0 = {
            "foo.json": {"bytes": 100},
            "foo.lottie": {"bytes": 50},
        }
        m1 = {
            "foo.lottie": {"bytes": 40},
        }
        paired = compare_baseline._pair_lottie_entries(m0, m1)
        self.assertEqual(
            [(lbl, a.get("bytes"), b.get("bytes")) for lbl, a, b in paired],
            [
                ("`foo.json`", 100, None),
                ("`foo.lottie`", 50, 40),
            ],
        )


if __name__ == "__main__":
    unittest.main()
