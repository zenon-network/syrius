#!/usr/bin/env python3
"""Single reproducible orchestrator for all Syrius performance & codebase benchmarks."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from bench_utils import (  # noqa: E402
    find_repo_root,
    merge_bench_json_records,
    parse_bench_json_lines,
)
from codebase_metrics import collect_codebase_metrics  # noqa: E402
from compare_baseline import render_report  # noqa: E402
from run_cold_start import (  # noqa: E402
    DEFAULT_EXIT_AFTER,
    DEFAULT_RETURNING_EXIT_AFTER,
    DEFAULT_RUNS,
    DEFAULT_TIMEOUT_S,
    DEFAULT_WARMUP,
    default_app_path,
    run_cold_start_benchmark,
)

SCHEMA_VERSION = "1.0"
DEFAULT_TEST_TIMEOUT_S = 300.0

DART_BENCHMARK_SUITES: Tuple[Tuple[str, List[str], bool], ...] = (
    (
        "rpc",
        ["flutter", "test", "-r", "expanded", "tool/benchmark/rpc_benchmark_test.dart"],
        False,
    ),
    (
        "ui_micro",
        ["flutter", "test", "-r", "expanded", "tool/benchmark/ui_micro_benchmark_test.dart"],
        False,
    ),
    (
        "io_and_assets",
        ["flutter", "test", "-r", "expanded", "tool/benchmark/io_and_assets_benchmark_test.dart"],
        False,
    ),
    (
        "ui_frame_timing",
        [
            "flutter",
            "drive",
            "-d",
            "macos",
            "--profile",
            "--driver=integration_test/benchmarks/driver.dart",
            "--target=integration_test/benchmarks/ui_frame_timing_benchmark_test.dart",
        ],
        True,
    ),
)


def _kill_process_group(proc: subprocess.Popen[str]) -> None:
    if proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except OSError:
        try:
            proc.kill()
        except OSError:
            pass


def run_dart_benchmark_suite(
    repo_root: Path,
    *,
    suite_key: str,
    command: Sequence[str],
    timeout_s: float = DEFAULT_TEST_TIMEOUT_S,
    verbose: bool = False,
) -> Dict[str, Any]:
    """Run a Flutter/Dart benchmark test command and parse `[BENCH_JSON]` output."""
    cmd_list = list(command)
    if verbose:
        print(f"[run_all] Running {suite_key}: {' '.join(cmd_list)}", file=sys.stderr)

    t0 = time.perf_counter()
    timed_out = False
    stdout_text = ""
    stderr_text = ""
    returncode: Optional[int] = None

    proc = subprocess.Popen(
        cmd_list,
        cwd=str(repo_root),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        start_new_session=True,
    )
    try:
        stdout_text, stderr_text = proc.communicate(timeout=timeout_s)
        returncode = proc.returncode
    except subprocess.TimeoutExpired as exc:
        timed_out = True
        _kill_process_group(proc)
        try:
            rem_out, rem_err = proc.communicate(timeout=5.0)
        except subprocess.TimeoutExpired:
            rem_out, rem_err = "", ""
        part_out = exc.output if isinstance(exc.output, str) else ""
        part_err = exc.stderr if isinstance(exc.stderr, str) else ""
        stdout_text = part_out + (rem_out or "")
        stderr_text = part_err + (rem_err or "")
        returncode = proc.returncode

    duration_s = round(time.perf_counter() - t0, 3)
    combined = stdout_text + "\n" + stderr_text
    records, parse_errors = parse_bench_json_lines(combined)
    merged_data = merge_bench_json_records(records)

    ok = (not timed_out) and (returncode == 0) and len(records) > 0
    status = "ok" if ok else "error"
    error_msg: Optional[str] = None
    if timed_out:
        error_msg = f"Suite '{suite_key}' timed out after {timeout_s}s"
    elif returncode != 0:
        error_msg = f"Suite '{suite_key}' exited with code {returncode}"
    elif len(records) == 0:
        error_msg = f"Suite '{suite_key}' passed but emitted 0 [BENCH_JSON] records"

    result: Dict[str, Any] = {
        "suite": suite_key,
        "status": status,
        "command": cmd_list,
        "returncode": returncode,
        "timed_out": timed_out,
        "duration_s": duration_s,
        "record_count": len(records),
        "parse_errors": parse_errors,
        "data": merged_data,
    }
    if error_msg:
        result["error"] = error_msg
        result["stdout_tail"] = stdout_text[-2000:]
        result["stderr_tail"] = stderr_text[-2000:]
    if verbose:
        print(
            f"[run_all] Finished {suite_key}: status={status} duration={duration_s}s records={len(records)}",
            file=sys.stderr,
        )
    return result


def _strip_duplicate_bundle(cold_start_dict: Optional[Dict[str, Any]]) -> Optional[Dict[str, Any]]:
    if not isinstance(cold_start_dict, dict):
        return cold_start_dict
    trimmed = dict(cold_start_dict)
    trimmed.pop("bundle", None)
    return trimmed


def run_all_benchmarks(
    repo_root: Path,
    *,
    mode: str = "release",
    runs: int = DEFAULT_RUNS,
    warmup: int = DEFAULT_WARMUP,
    exit_after: str = DEFAULT_EXIT_AFTER,
    returning_exit_after: str = DEFAULT_RETURNING_EXIT_AFTER,
    cold_start_timeout_s: float = DEFAULT_TIMEOUT_S,
    test_timeout_s: float = DEFAULT_TEST_TIMEOUT_S,
    skip_build: bool = False,
    skip_cold_start: bool = False,
    skip_returning_user: bool = False,
    skip_dart_tests: bool = False,
    skip_profile_ui: bool = False,
    znn_data_dir: Optional[str] = None,
    app_path_override: Optional[Path] = None,
    returning_app_path_override: Optional[Path] = None,
    verbose: bool = False,
) -> Dict[str, Any]:
    """Run all Stage 1 benchmarks and assemble a unified deduplicated JSON snapshot."""
    failures: List[str] = []
    started_utc = (
        dt.datetime.now(dt.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z")
    )

    # 1a. First-run cold-start benchmark (`access_ready`).
    cold_start_result: Optional[Dict[str, Any]] = None
    if skip_cold_start:
        cold_start_result = {"status": "skipped", "ok": True}
    else:
        if verbose:
            print(
                f"[run_all] Running first-run cold-start benchmark "
                f"(mode={mode}, exit_after={exit_after}, runs={runs}, warmup={warmup}) ...",
                file=sys.stderr,
            )
        cold_start_result = run_cold_start_benchmark(
            repo_root,
            mode=mode,
            runs=runs,
            warmup=warmup,
            exit_after=exit_after,
            timeout_s=cold_start_timeout_s,
            skip_build=skip_build,
            znn_data_dir=znn_data_dir,
            app_path_override=app_path_override,
            seed_returning_user=False,
            verbose=verbose,
        )
        if not cold_start_result.get("ok"):
            failures.append(
                cold_start_result.get("error")
                or "cold_start (first-run) benchmark had failed or timed-out runs"
            )

    # 1b. Returning-user cold-start benchmark (`lock_ready`, synthetic dummy keystore).
    returning_cold_start_result: Optional[Dict[str, Any]] = None
    if skip_cold_start or skip_returning_user:
        returning_cold_start_result = {"status": "skipped", "ok": True}
    elif skip_build and returning_app_path_override is None:
        returning_cold_start_result = {
            "status": "skipped",
            "ok": True,
            "reason": "skip_build enabled without --returning-app-path",
        }
    else:
        if verbose:
            print(
                f"[run_all] Running returning-user cold-start benchmark "
                f"(mode={mode}, exit_after={returning_exit_after}, runs={runs}, warmup={warmup}) ...",
                file=sys.stderr,
            )
        returning_cold_start_result = run_cold_start_benchmark(
            repo_root,
            mode=mode,
            runs=runs,
            warmup=warmup,
            exit_after=returning_exit_after,
            timeout_s=cold_start_timeout_s,
            skip_build=skip_build,
            znn_data_dir=znn_data_dir,
            app_path_override=returning_app_path_override or app_path_override,
            seed_returning_user=True,
            verbose=verbose,
        )
        if not returning_cold_start_result.get("ok"):
            failures.append(
                returning_cold_start_result.get("error")
                or "cold_start_returning_user benchmark had failed or timed-out runs"
            )

    # 2. Codebase, asset, dependency, bundle, and environment metrics.
    resolved_app: Optional[Path] = None
    if app_path_override is not None and app_path_override.exists():
        resolved_app = app_path_override.resolve()
    else:
        cand = default_app_path(repo_root, mode)
        if cand.is_dir():
            resolved_app = cand.resolve()

    if verbose:
        print("[run_all] Collecting codebase metrics ...", file=sys.stderr)
    codebase_raw = collect_codebase_metrics(
        repo_root,
        app_path=resolved_app,
        auto_app_path=resolved_app is None,
        include_toolchain=True,
    )
    environment = codebase_raw.get("environment")
    codebase_result = {k: v for k, v in codebase_raw.items() if k != "environment"}

    # Deduplicate full bundle payload (already stored in codebase_metrics.app_bundle).
    if codebase_result.get("app_bundle") is not None:
        cold_start_result = _strip_duplicate_bundle(cold_start_result)
        returning_cold_start_result = _strip_duplicate_bundle(
            returning_cold_start_result
        )

    # 3. Flutter/Dart benchmark suites.
    benchmarks: Dict[str, Dict[str, Any]] = {}
    for suite_key, command, is_profile_ui in DART_BENCHMARK_SUITES:
        if skip_dart_tests or (is_profile_ui and skip_profile_ui):
            benchmarks[suite_key] = {
                "suite": suite_key,
                "status": "skipped",
                "command": list(command),
                "data": {},
            }
            continue

        suite_res = run_dart_benchmark_suite(
            repo_root,
            suite_key=suite_key,
            command=command,
            timeout_s=test_timeout_s,
            verbose=verbose,
        )
        benchmarks[suite_key] = suite_res
        if suite_res["status"] != "ok":
            failures.append(suite_res.get("error") or f"Suite '{suite_key}' failed")

    return {
        "schema_version": SCHEMA_VERSION,
        "generated_at_utc": started_utc,
        "ok": len(failures) == 0,
        "environment": environment,
        "codebase_metrics": codebase_result,
        "cold_start": cold_start_result,
        "cold_start_returning_user": returning_cold_start_result,
        "benchmarks": benchmarks,
        "failures": failures,
    }


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Run the complete Syrius reproducible benchmark harness and emit unified JSON."
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=None,
        help="Repository root path (auto-detected if omitted).",
    )
    parser.add_argument(
        "--out",
        type=Path,
        required=True,
        help="Output JSON snapshot path (e.g. docs/performance/baseline.json).",
    )
    parser.add_argument(
        "--markdown-out",
        type=Path,
        default=None,
        help="Optional Markdown report path rendered via compare_baseline.py.",
    )
    parser.add_argument(
        "--baseline",
        type=Path,
        default=None,
        help="Optional baseline JSON for --markdown-out delta comparison (if omitted, renders initial scorecard).",
    )
    parser.add_argument(
        "--base",
        type=Path,
        default=None,
        help="Optional PR base JSON for --markdown-out three-way delta comparison.",
    )
    parser.add_argument(
        "--mode",
        choices=("release", "profile"),
        default="release",
        help="macOS build mode for cold-start benchmark (default: release).",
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
        help=f"Number of warmup cold-start runs (default: {DEFAULT_WARMUP}).",
    )
    parser.add_argument(
        "--exit-after",
        default=DEFAULT_EXIT_AFTER,
        help=f"First-run SYRIUS_PERF_EXIT_AFTER milestone (default: {DEFAULT_EXIT_AFTER}).",
    )
    parser.add_argument(
        "--returning-exit-after",
        default=DEFAULT_RETURNING_EXIT_AFTER,
        help=f"Returning-user SYRIUS_PERF_EXIT_AFTER milestone (default: {DEFAULT_RETURNING_EXIT_AFTER}).",
    )
    parser.add_argument(
        "--cold-start-timeout",
        type=float,
        default=DEFAULT_TIMEOUT_S,
        help=f"Per-run cold-start timeout in seconds (default: {DEFAULT_TIMEOUT_S}).",
    )
    parser.add_argument(
        "--test-timeout",
        type=float,
        default=DEFAULT_TEST_TIMEOUT_S,
        help=f"Per-suite Flutter test timeout in seconds (default: {DEFAULT_TEST_TIMEOUT_S}).",
    )
    parser.add_argument(
        "--skip-build",
        action="store_true",
        help="Skip `flutter build macos` during cold-start benchmark.",
    )
    parser.add_argument(
        "--skip-cold-start",
        action="store_true",
        help="Skip both first-run and returning-user cold-start benchmarks.",
    )
    parser.add_argument(
        "--skip-returning-user",
        action="store_true",
        help="Skip the returning-user (`lock_ready`) cold-start benchmark.",
    )
    parser.add_argument(
        "--skip-dart-tests",
        action="store_true",
        help="Skip all Dart/Flutter benchmark test suites.",
    )
    parser.add_argument(
        "--skip-profile-ui",
        action="store_true",
        help="Skip the macOS `--profile` flutter drive frame-timing benchmark.",
    )
    parser.add_argument(
        "--znn-data-dir",
        default=None,
        help="Optional --dart-define=ZNN_DATA_DIRECTORY passed to cold-start build.",
    )
    parser.add_argument(
        "--app-path",
        type=Path,
        default=None,
        help="Optional explicit macOS .app path for first-run cold start.",
    )
    parser.add_argument(
        "--returning-app-path",
        type=Path,
        default=None,
        help="Optional explicit macOS .app path for returning-user (`lock_ready`) cold start.",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="Log progress to stderr.",
    )
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)
    repo_root = args.repo_root.resolve() if args.repo_root else find_repo_root()

    snapshot = run_all_benchmarks(
        repo_root,
        mode=args.mode,
        runs=args.runs,
        warmup=args.warmup,
        exit_after=args.exit_after,
        returning_exit_after=args.returning_exit_after,
        cold_start_timeout_s=args.cold_start_timeout,
        test_timeout_s=args.test_timeout,
        skip_build=args.skip_build,
        skip_cold_start=args.skip_cold_start,
        skip_returning_user=args.skip_returning_user,
        skip_dart_tests=args.skip_dart_tests,
        skip_profile_ui=args.skip_profile_ui,
        znn_data_dir=args.znn_data_dir,
        app_path_override=args.app_path,
        returning_app_path_override=args.returning_app_path,
        verbose=args.verbose,
    )

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(snapshot, indent=2) + "\n", encoding="utf-8")

    if args.markdown_out is not None:
        if args.baseline is not None:
            baseline_data = json.loads(args.baseline.read_text(encoding="utf-8"))
            base_data = (
                json.loads(args.base.read_text(encoding="utf-8"))
                if args.base is not None
                else None
            )
            md = render_report(baseline_data, base=base_data, head=snapshot)
        else:
            md = render_report(snapshot)
        args.markdown_out.parent.mkdir(parents=True, exist_ok=True)
        args.markdown_out.write_text(md, encoding="utf-8")

    if snapshot["failures"]:
        for err in snapshot["failures"]:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
