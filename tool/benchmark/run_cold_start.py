#!/usr/bin/env python3
"""Build and benchmark Syrius macOS cold-start latency, perf spans, peak RSS, and bundle size."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from bench_utils import (  # noqa: E402
    compute_stats,
    find_repo_root,
    measure_macos_app_bundle,
    parse_syrius_perf_lines,
    parse_time_l_output,
)

SCHEMA_VERSION = "1.0"
APP_BUNDLE_NAME = "s y r i u s.app"
APP_BINARY_NAME = "s y r i u s"
DEFAULT_EXIT_AFTER = "access_ready"
DEFAULT_RUNS = 7
DEFAULT_WARMUP = 1
DEFAULT_TIMEOUT_S = 45.0
DEFAULT_COOLDOWN_S = 0.25


def default_app_path(repo_root: Path, mode: str) -> Path:
    product_dir = "Release" if mode == "release" else "Profile"
    return (
        repo_root
        / "build"
        / "macos"
        / "Build"
        / "Products"
        / product_dir
        / APP_BUNDLE_NAME
    )


def binary_path_for_app(app_path: Path) -> Path:
    return app_path / "Contents" / "MacOS" / APP_BINARY_NAME


def build_macos_app(
    repo_root: Path,
    *,
    mode: str,
    exit_after: str,
    znn_data_dir: Optional[str] = None,
    extra_dart_defines: Sequence[str] = (),
    verbose: bool = False,
) -> Dict[str, Any]:
    """Build the macOS app with SYRIUS_PERF_TRACE enabled."""
    mode_flag = "--release" if mode == "release" else "--profile"
    cmd: List[str] = [
        "flutter",
        "build",
        "macos",
        mode_flag,
        "--dart-define=SYRIUS_PERF_TRACE=true",
    ]
    if exit_after:
        cmd.append(f"--dart-define=SYRIUS_PERF_EXIT_AFTER={exit_after}")
    if znn_data_dir:
        cmd.append(f"--dart-define=ZNN_DATA_DIRECTORY={znn_data_dir}")
    for define in extra_dart_defines:
        cmd.append(f"--dart-define={define}")

    start = time.perf_counter()
    if verbose:
        print(f"[cold-start] Building: {' '.join(cmd)}", file=sys.stderr)
        proc = subprocess.run(cmd, cwd=str(repo_root), check=False)
        stdout_tail = ""
        stderr_tail = ""
    else:
        proc = subprocess.run(
            cmd,
            cwd=str(repo_root),
            capture_output=True,
            text=True,
            check=False,
        )
        stdout_tail = (proc.stdout or "")[-2000:]
        stderr_tail = (proc.stderr or "")[-2000:]
    duration_s = round(time.perf_counter() - start, 3)

    result: Dict[str, Any] = {
        "skipped": False,
        "command": cmd,
        "returncode": proc.returncode,
        "duration_s": duration_s,
    }
    if proc.returncode != 0:
        result["stdout_tail"] = stdout_tail
        result["stderr_tail"] = stderr_tail
    return result


def _terminate_process_group(proc: subprocess.Popen[str]) -> None:
    """Force-kill the entire process group with SIGKILL so macOS quit intercept cannot hang."""
    if proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except OSError:
        try:
            proc.kill()
        except OSError:
            pass


def run_single_iteration(
    binary_path: Path,
    *,
    run_label: str,
    run_index: int,
    is_warmup: bool,
    timeout_s: float,
    exit_after: str,
    seed_home: Optional[Path] = None,
    keep_temp: bool = False,
    time_binary: str = "/usr/bin/time",
    tmp_base: Optional[Path] = None,
) -> Dict[str, Any]:
    """Execute one isolated cold-start run wrapped with `/usr/bin/time -l`."""
    base_dir = tmp_base or Path("/tmp")
    temp_home = base_dir / f"syrius_cold_bench_{os.getpid()}_{run_label}"
    if temp_home.exists():
        shutil.rmtree(temp_home, ignore_errors=True)
    temp_home.mkdir(parents=True, exist_ok=True)

    try:
        if seed_home is not None and seed_home.is_dir():
            shutil.copytree(seed_home, temp_home, dirs_exist_ok=True)

        env = os.environ.copy()
        env["HOME"] = str(temp_home)
        # Keep host TMPDIR intact so purgeLegacyPlaintextHydratedStorage exercises
        # the real desktop startup path when ZNN_DATA_DIRECTORY is empty.

        cmd: List[str]
        use_time_l = bool(time_binary) and Path(time_binary).exists()
        if use_time_l:
            cmd = [time_binary, "-l", str(binary_path)]
        else:
            cmd = [str(binary_path)]

        timed_out = False
        stdout_text = ""
        stderr_text = ""
        returncode: Optional[int] = None

        t0 = time.perf_counter()
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            env=env,
            start_new_session=True,
        )
        try:
            stdout_text, stderr_text = proc.communicate(timeout=timeout_s)
            returncode = proc.returncode
        except subprocess.TimeoutExpired as exc:
            timed_out = True
            _terminate_process_group(proc)
            try:
                rem_out, rem_err = proc.communicate(timeout=5.0)
            except subprocess.TimeoutExpired:
                rem_out, rem_err = "", ""
            part_out = exc.output if isinstance(exc.output, str) else ""
            part_err = exc.stderr if isinstance(exc.stderr, str) else ""
            stdout_text = part_out + (rem_out or "")
            stderr_text = part_err + (rem_err or "")
            returncode = proc.returncode

        wall_clock_ms = round((time.perf_counter() - t0) * 1000.0, 3)

        time_l = parse_time_l_output(stderr_text)
        # Scan stdout first, then stderr in case debugPrint/stderr carried perf lines.
        perf = parse_syrius_perf_lines(stdout_text + "\n" + stderr_text)
        target_seen = (
            bool(exit_after) and exit_after in perf["milestones_ms"]
        )
        ok = (not timed_out) and (returncode == 0)

        sample: Dict[str, Any] = {
            "run_label": run_label,
            "run_index": run_index,
            "is_warmup": is_warmup,
            "ok": ok,
            "timed_out": timed_out,
            "returncode": returncode,
            "wall_clock_ms": wall_clock_ms,
            "peak_rss_bytes": time_l.get("max_rss_bytes"),
            "peak_rss_mb": time_l.get("peak_rss_mb"),
            "peak_memory_footprint_bytes": time_l.get(
                "peak_memory_footprint_bytes"
            ),
            "peak_memory_footprint_mb": time_l.get("peak_memory_footprint_mb"),
            "time_l": time_l,
            "target_milestone": exit_after or None,
            "target_milestone_seen": target_seen,
            "perf_event_count": perf["event_count"],
            "parse_errors": perf["parse_errors"],
            "milestones_ms": perf["milestones_ms"],
            "spans_ms": perf["spans_ms"],
            "span_starts_ms": perf["span_starts_ms"],
            "derived_ms": perf["derived_ms"],
        }
        if not ok:
            sample["stdout_tail"] = stdout_text[-1500:]
            sample["stderr_tail"] = stderr_text[-1500:]
        return sample
    finally:
        if not keep_temp:
            shutil.rmtree(temp_home, ignore_errors=True)


def aggregate_cold_start_runs(
    measured_runs: Sequence[Dict[str, Any]],
) -> Dict[str, Any]:
    """Aggregate median/p95/min/max/mean stats across successful measured cold-start runs."""
    ok_runs = [r for r in measured_runs if r.get("ok")]
    failed_runs = [r for r in measured_runs if not r.get("ok")]

    summary: Dict[str, Any] = {
        "total_measured_runs": len(measured_runs),
        "successful_runs": len(ok_runs),
        "failed_runs": len(failed_runs),
        "wall_clock_ms": None,
        "peak_rss_mb": None,
        "peak_rss_bytes": None,
        "peak_memory_footprint_mb": None,
        "milestones_ms": {},
        "spans_ms": {},
        "derived_ms": {},
    }

    if not ok_runs:
        return summary

    summary["wall_clock_ms"] = compute_stats(
        [float(r["wall_clock_ms"]) for r in ok_runs]
    )

    rss_mb_vals = [
        float(r["peak_rss_mb"])
        for r in ok_runs
        if r.get("peak_rss_mb") is not None
    ]
    if rss_mb_vals:
        summary["peak_rss_mb"] = compute_stats(rss_mb_vals)

    rss_byte_vals = [
        float(r["peak_rss_bytes"])
        for r in ok_runs
        if r.get("peak_rss_bytes") is not None
    ]
    if rss_byte_vals:
        summary["peak_rss_bytes"] = compute_stats(rss_byte_vals, decimals=0)

    fp_mb_vals = [
        float(r["peak_memory_footprint_mb"])
        for r in ok_runs
        if r.get("peak_memory_footprint_mb") is not None
    ]
    if fp_mb_vals:
        summary["peak_memory_footprint_mb"] = compute_stats(fp_mb_vals)

    # Preserve first-seen insertion order of milestones, spans, and derived metrics.
    milestone_keys: List[str] = []
    span_keys: List[str] = []
    derived_keys: List[str] = []
    for run in ok_runs:
        for k in run.get("milestones_ms", {}):
            if k not in milestone_keys:
                milestone_keys.append(k)
        for k in run.get("spans_ms", {}):
            if k not in span_keys:
                span_keys.append(k)
        for k in run.get("derived_ms", {}):
            if k not in derived_keys:
                derived_keys.append(k)

    for k in milestone_keys:
        vals = [
            float(r["milestones_ms"][k])
            for r in ok_runs
            if k in r.get("milestones_ms", {})
        ]
        if vals:
            summary["milestones_ms"][k] = compute_stats(vals)

    for k in span_keys:
        vals = [
            float(r["spans_ms"][k])
            for r in ok_runs
            if k in r.get("spans_ms", {})
        ]
        if vals:
            summary["spans_ms"][k] = compute_stats(vals)

    for k in derived_keys:
        vals = [
            float(r["derived_ms"][k])
            for r in ok_runs
            if k in r.get("derived_ms", {})
        ]
        if vals:
            summary["derived_ms"][k] = compute_stats(vals)

    return summary


def run_cold_start_benchmark(
    repo_root: Path,
    *,
    mode: str = "release",
    runs: int = DEFAULT_RUNS,
    warmup: int = DEFAULT_WARMUP,
    exit_after: str = DEFAULT_EXIT_AFTER,
    timeout_s: float = DEFAULT_TIMEOUT_S,
    cooldown_s: float = DEFAULT_COOLDOWN_S,
    skip_build: bool = False,
    znn_data_dir: Optional[str] = None,
    app_path_override: Optional[Path] = None,
    seed_home: Optional[Path] = None,
    keep_temp: bool = False,
    verbose: bool = False,
) -> Dict[str, Any]:
    """Build (unless skipped) and run warmup + measured isolated cold-start iterations."""
    app_path = (
        app_path_override.resolve()
        if app_path_override is not None
        else default_app_path(repo_root, mode)
    )
    binary_path = binary_path_for_app(app_path)
    warnings: List[str] = []

    if skip_build:
        build_info: Dict[str, Any] = {"skipped": True, "returncode": 0}
    else:
        build_info = build_macos_app(
            repo_root,
            mode=mode,
            exit_after=exit_after,
            znn_data_dir=znn_data_dir,
            verbose=verbose,
        )
        if build_info["returncode"] != 0:
            return {
                "schema_version": SCHEMA_VERSION,
                "timestamp_utc": dt.datetime.now(dt.timezone.utc)
                .replace(microsecond=0)
                .isoformat()
                .replace("+00:00", "Z"),
                "ok": False,
                "error": f"flutter build macos failed with exit code {build_info['returncode']}",
                "config": {
                    "mode": mode,
                    "runs": runs,
                    "warmup": warmup,
                    "exit_after": exit_after,
                    "timeout_s": timeout_s,
                    "skip_build": skip_build,
                    "znn_data_dir": znn_data_dir,
                    "app_path": str(app_path),
                    "binary_path": str(binary_path),
                },
                "build": build_info,
                "bundle": None,
                "bundle_size_mb": None,
                "summary": None,
                "warmup_runs": [],
                "runs": [],
                "warnings": warnings,
            }

    if not binary_path.is_file():
        return {
            "schema_version": SCHEMA_VERSION,
            "timestamp_utc": dt.datetime.now(dt.timezone.utc)
            .replace(microsecond=0)
            .isoformat()
            .replace("+00:00", "Z"),
            "ok": False,
            "error": f"Built binary not found at: {binary_path}",
            "config": {
                "mode": mode,
                "runs": runs,
                "warmup": warmup,
                "exit_after": exit_after,
                "timeout_s": timeout_s,
                "skip_build": skip_build,
                "znn_data_dir": znn_data_dir,
                "app_path": str(app_path),
                "binary_path": str(binary_path),
            },
            "build": build_info,
            "bundle": measure_macos_app_bundle(app_path),
            "bundle_size_mb": None,
            "summary": None,
            "warmup_runs": [],
            "runs": [],
            "warnings": warnings,
        }

    bundle = measure_macos_app_bundle(app_path)
    warmup_runs: List[Dict[str, Any]] = []
    measured_runs: List[Dict[str, Any]] = []

    for i in range(warmup):
        if verbose:
            print(
                f"[cold-start] Warmup {i + 1}/{warmup} ...", file=sys.stderr
            )
        sample = run_single_iteration(
            binary_path,
            run_label=f"warmup_{i + 1}",
            run_index=i + 1,
            is_warmup=True,
            timeout_s=timeout_s,
            exit_after=exit_after,
            seed_home=seed_home,
            keep_temp=keep_temp,
        )
        warmup_runs.append(sample)
        if cooldown_s > 0:
            time.sleep(cooldown_s)

    for i in range(runs):
        if verbose:
            print(f"[cold-start] Run {i + 1}/{runs} ...", file=sys.stderr)
        sample = run_single_iteration(
            binary_path,
            run_label=f"run_{i + 1}",
            run_index=i + 1,
            is_warmup=False,
            timeout_s=timeout_s,
            exit_after=exit_after,
            seed_home=seed_home,
            keep_temp=keep_temp,
        )
        measured_runs.append(sample)
        if verbose:
            target_ms = sample["milestones_ms"].get(exit_after)
            print(
                f"[cold-start]   ok={sample['ok']} wall={sample['wall_clock_ms']}ms "
                f"{exit_after}={target_ms}ms rss={sample['peak_rss_mb']}MiB",
                file=sys.stderr,
            )
        if cooldown_s > 0 and i + 1 < runs:
            time.sleep(cooldown_s)

    summary = aggregate_cold_start_runs(measured_runs)

    if summary["successful_runs"] > 0:
        if all(r["perf_event_count"] == 0 for r in measured_runs if r["ok"]):
            warnings.append(
                "No [SYRIUS_PERF] events observed in successful runs; verify SYRIUS_PERF_TRACE=true."
            )
        elif exit_after and not any(
            r["target_milestone_seen"] for r in measured_runs if r["ok"]
        ):
            warnings.append(
                f"Target milestone '{exit_after}' was not observed in [SYRIUS_PERF] events."
            )

    overall_ok = summary["successful_runs"] > 0 and summary["failed_runs"] == 0
    if summary["successful_runs"] > 0 and summary["failed_runs"] > 0:
        warnings.append(
            f"{summary['failed_runs']}/{runs} measured runs failed or timed out."
        )

    return {
        "schema_version": SCHEMA_VERSION,
        "timestamp_utc": dt.datetime.now(dt.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "ok": overall_ok,
        "config": {
            "mode": mode,
            "runs": runs,
            "warmup": warmup,
            "exit_after": exit_after,
            "timeout_s": timeout_s,
            "cooldown_s": cooldown_s,
            "skip_build": skip_build,
            "znn_data_dir": znn_data_dir,
            "seed_home": str(seed_home.resolve()) if seed_home else None,
            "app_path": str(app_path),
            "binary_path": str(binary_path),
        },
        "build": build_info,
        "bundle": bundle,
        "bundle_size_bytes": bundle.get("total_bytes"),
        "bundle_size_mb": bundle.get("total_mib"),
        "bundle_size_si_mb": bundle.get("total_mb"),
        "summary": summary,
        "warmup_runs": warmup_runs,
        "runs": measured_runs,
        "warnings": warnings,
    }


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Run reproducible isolated macOS cold-start benchmarks for Syrius."
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=None,
        help="Repository root directory (auto-detected if omitted).",
    )
    parser.add_argument(
        "--mode",
        choices=("release", "profile"),
        default="release",
        help="Flutter macOS build mode (default: release).",
    )
    parser.add_argument(
        "--runs",
        type=int,
        default=DEFAULT_RUNS,
        help=f"Number of measured cold-start runs (default: {DEFAULT_RUNS}).",
    )
    parser.add_argument(
        "--warmup",
        type=int,
        default=DEFAULT_WARMUP,
        help=f"Number of discarded warmup runs before measured runs (default: {DEFAULT_WARMUP}).",
    )
    parser.add_argument(
        "--exit-after",
        default=DEFAULT_EXIT_AFTER,
        help=f"SYRIUS_PERF_EXIT_AFTER milestone (default: {DEFAULT_EXIT_AFTER}).",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=DEFAULT_TIMEOUT_S,
        help=f"Per-run safety timeout in seconds before SIGKILL (default: {DEFAULT_TIMEOUT_S}).",
    )
    parser.add_argument(
        "--cooldown",
        type=float,
        default=DEFAULT_COOLDOWN_S,
        help=f"Pause in seconds between launches (default: {DEFAULT_COOLDOWN_S}).",
    )
    parser.add_argument(
        "--skip-build",
        action="store_true",
        help="Skip `flutter build macos` and reuse existing built .app bundle.",
    )
    parser.add_argument(
        "--znn-data-dir",
        default=None,
        help="Optional --dart-define=ZNN_DATA_DIRECTORY value passed during build.",
    )
    parser.add_argument(
        "--app-path",
        type=Path,
        default=None,
        help="Optional explicit path to `s y r i u s.app`.",
    )
    parser.add_argument(
        "--seed-home",
        type=Path,
        default=None,
        help="Optional directory template copied into each isolated HOME before launch.",
    )
    parser.add_argument(
        "--keep-temp",
        action="store_true",
        help="Keep per-run /tmp/syrius_cold_bench_* directories for debugging.",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
        help="Optional output JSON file path.",
    )
    parser.add_argument(
        "--quiet",
        action="store_true",
        help="Do not print JSON to stdout.",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="Log build and per-run progress to stderr.",
    )
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)
    if args.runs < 1:
        print("ERROR: --runs must be >= 1", file=sys.stderr)
        return 2
    if args.warmup < 0:
        print("ERROR: --warmup must be >= 0", file=sys.stderr)
        return 2

    repo_root = args.repo_root.resolve() if args.repo_root else find_repo_root()
    result = run_cold_start_benchmark(
        repo_root,
        mode=args.mode,
        runs=args.runs,
        warmup=args.warmup,
        exit_after=args.exit_after,
        timeout_s=args.timeout,
        cooldown_s=args.cooldown,
        skip_build=args.skip_build,
        znn_data_dir=args.znn_data_dir,
        app_path_override=args.app_path,
        seed_home=args.seed_home,
        keep_temp=args.keep_temp,
        verbose=args.verbose,
    )

    encoded = json.dumps(result, indent=2)
    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(encoded + "\n", encoding="utf-8")
    if not args.quiet:
        print(encoded)

    summary = result.get("summary") or {}
    if not result.get("ok") and summary.get("successful_runs", 0) == 0:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
