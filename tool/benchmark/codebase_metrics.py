#!/usr/bin/env python3
"""Compute reproducible codebase, asset, dependency, bundle, and environment metrics."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import platform
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from bench_utils import (  # noqa: E402
    bytes_to_mb,
    bytes_to_mib,
    find_repo_root,
    measure_macos_app_bundle,
    size_dict,
)

SCHEMA_VERSION = "1.0"
DART_SCOPES = ("lib", "test", "integration_test", "tool")
DEFAULT_RELEASE_APP_REL = Path(
    "build/macos/Build/Products/Release/s y r i u s.app"
)
PRE_PR_DEVELOP_REFERENCE: Dict[str, Any] = {
    "commit": "6f8a7d227",
    "branch": "develop",
    "note": (
        "Pre-Stage-1 develop reference prior to opt-in perf tracing and "
        "tool/benchmark harness additions."
    ),
    "scopes": {
        "lib": {
            "hand_written": {"files": 892, "loc": 153809},
            "generated": {"files": 31, "loc": 17097},
        },
        "test": {
            "hand_written": {"files": 240, "loc": 121138},
            "generated": {"files": 0, "loc": 0},
        },
        "integration_test": {
            "hand_written": {"files": 38, "loc": 4529},
            "generated": {"files": 8, "loc": 610},
        },
        "tool": {
            "hand_written": {"files": 1, "loc": 119},
            "generated": {"files": 0, "loc": 0},
        },
    },
}


def _run_cmd(
    cmd: List[str],
    *,
    cwd: Optional[Path] = None,
    timeout: int = 15,
) -> Optional[str]:
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(cwd) if cwd else None,
            capture_output=True,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0:
        return None
    return (proc.stdout or proc.stderr or "").strip()


def classify_dart_file(rel_posix: str, first_bytes: bytes) -> Optional[str]:
    """Return generated-file category string, or None if hand-written."""
    name = rel_posix.rsplit("/", 1)[-1]
    if name.endswith(".g.dart"):
        return "g_dart"
    if name.endswith(".freezed.dart"):
        return "freezed_dart"
    if rel_posix.startswith("lib/l10n/app_localizations") and name.endswith(".dart"):
        return "l10n"
    if rel_posix.startswith("integration_test/") and name.endswith("_test.dart"):
        if rel_posix.startswith("integration_test/features/"):
            return "bdd_generated"
        head_text = first_bytes.decode("utf-8", errors="ignore").lstrip()
        if head_text.startswith("// GENERATED CODE"):
            return "bdd_generated"
    return None


def _count_lines(raw_bytes: bytes) -> int:
    return len(raw_bytes.splitlines())


def _lib_bucket(rel_posix: str) -> str:
    """Group lib/ paths into clean top-level buckets matching audit #10."""
    parts = rel_posix.split("/")
    if len(parts) <= 2:
        return "(root)"
    if parts[1] == "rearchitecture" and len(parts) >= 3:
        if parts[2] in ("features", "utils", "transfer"):
            return f"rearchitecture/{parts[2]}"
        return "rearchitecture"
    return parts[1]


def collect_dart_metrics(repo_root: Path) -> Dict[str, Any]:
    """Count hand-written and generated Dart files and LOC across standard scopes."""
    by_scope: Dict[str, Dict[str, Any]] = {}
    generated_breakdown: Dict[str, Dict[str, int]] = {
        "g_dart": {"files": 0, "loc": 0},
        "freezed_dart": {"files": 0, "loc": 0},
        "l10n": {"files": 0, "loc": 0},
        "bdd_generated": {"files": 0, "loc": 0},
    }
    lib_hand_by_dir: Dict[str, Dict[str, int]] = {}

    total_hand_files = 0
    total_hand_loc = 0
    total_gen_files = 0
    total_gen_loc = 0
    tool_excl_bench = {"files": 0, "loc": 0}
    integration_excl_bench = {"files": 0, "loc": 0}

    for scope in DART_SCOPES:
        scope_dir = repo_root / scope
        hand_files = 0
        hand_loc = 0
        gen_files = 0
        gen_loc = 0
        scope_gen_breakdown: Dict[str, Dict[str, int]] = {}

        if scope_dir.is_dir():
            for path in sorted(scope_dir.rglob("*.dart")):
                if not path.is_file() or path.is_symlink():
                    continue
                rel_posix = path.relative_to(repo_root).as_posix()
                raw = path.read_bytes()
                loc = _count_lines(raw)
                gen_cat = classify_dart_file(rel_posix, raw[:256])
                if gen_cat is not None:
                    gen_files += 1
                    gen_loc += loc
                    generated_breakdown[gen_cat]["files"] += 1
                    generated_breakdown[gen_cat]["loc"] += loc
                    cat_entry = scope_gen_breakdown.setdefault(
                        gen_cat, {"files": 0, "loc": 0}
                    )
                    cat_entry["files"] += 1
                    cat_entry["loc"] += loc
                else:
                    hand_files += 1
                    hand_loc += loc
                    if scope == "lib":
                        bucket = _lib_bucket(rel_posix)
                        b_entry = lib_hand_by_dir.setdefault(
                            bucket, {"files": 0, "loc": 0}
                        )
                        b_entry["files"] += 1
                        b_entry["loc"] += loc
                    elif scope == "tool" and not rel_posix.startswith("tool/benchmark/"):
                        tool_excl_bench["files"] += 1
                        tool_excl_bench["loc"] += loc
                    elif scope == "integration_test" and not rel_posix.startswith(
                        "integration_test/benchmarks/"
                    ):
                        integration_excl_bench["files"] += 1
                        integration_excl_bench["loc"] += loc

        total_hand_files += hand_files
        total_hand_loc += hand_loc
        total_gen_files += gen_files
        total_gen_loc += gen_loc

        by_scope[scope] = {
            "hand_written": {"files": hand_files, "loc": hand_loc},
            "generated": {
                "files": gen_files,
                "loc": gen_loc,
                "by_category": scope_gen_breakdown,
            },
            "total": {
                "files": hand_files + gen_files,
                "loc": hand_loc + gen_loc,
            },
        }

    features_dir = repo_root / "lib" / "rearchitecture" / "features"
    feature_folders: List[str] = []
    if features_dir.is_dir():
        feature_folders = sorted(
            p.name
            for p in features_dir.iterdir()
            if p.is_dir() and not p.name.startswith(".")
        )

    sorted_lib_buckets = dict(
        sorted(
            lib_hand_by_dir.items(),
            key=lambda kv: (-kv[1]["loc"], kv[0]),
        )
    )

    return {
        "scopes": by_scope,
        "scopes_excluding_benchmarks": {
            "tool": tool_excl_bench,
            "integration_test": integration_excl_bench,
        },
        "pre_pr_develop_reference": PRE_PR_DEVELOP_REFERENCE,
        "totals": {
            "hand_written": {"files": total_hand_files, "loc": total_hand_loc},
            "generated": {
                "files": total_gen_files,
                "loc": total_gen_loc,
                "by_category": generated_breakdown,
            },
            "total": {
                "files": total_hand_files + total_gen_files,
                "loc": total_hand_loc + total_gen_loc,
            },
        },
        "lib_hand_written_by_dir": sorted_lib_buckets,
        "rearchitecture_features": {
            "folder_count": len(feature_folders),
            "folders": feature_folders,
        },
    }


def parse_pubspec_yaml_sections(text: str) -> Dict[str, List[str]]:
    """Parse direct keys under dependencies/dev_dependencies/dependency_overrides."""
    target_sections = ("dependencies", "dev_dependencies", "dependency_overrides")
    found: Dict[str, List[str]] = {sec: [] for sec in target_sections}

    current_section: Optional[str] = None
    entry_indent: Optional[int] = None

    for raw_line in text.splitlines():
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        if indent == 0:
            key = stripped.split(":", 1)[0].strip()
            if key in found and ":" in stripped:
                current_section = key
                entry_indent = None
            else:
                current_section = None
                entry_indent = None
            continue

        if current_section is None:
            continue

        if entry_indent is None:
            entry_indent = indent

        if indent == entry_indent and ":" in stripped:
            pkg = stripped.split(":", 1)[0].strip().strip("\"'")
            if pkg:
                found[current_section].append(pkg)

    for sec in target_sections:
        found[sec] = sorted(set(found[sec]))
    return found


def parse_pubspec_lock(text: str) -> Dict[str, Any]:
    """Parse package counts and dependency/source breakdowns from pubspec.lock."""
    packages: Dict[str, Dict[str, str]] = {}
    in_packages = False
    pkg_indent: Optional[int] = None
    attr_indent: Optional[int] = None
    current_pkg: Optional[str] = None

    for raw_line in text.splitlines():
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        if indent == 0:
            in_packages = stripped.startswith("packages:")
            pkg_indent = None
            attr_indent = None
            current_pkg = None
            continue

        if not in_packages:
            continue

        if pkg_indent is None:
            pkg_indent = indent

        if indent == pkg_indent and stripped.endswith(":"):
            current_pkg = stripped[:-1].strip().strip("\"'")
            packages[current_pkg] = {}
            attr_indent = None
        elif current_pkg is not None:
            if attr_indent is None:
                attr_indent = indent
            if indent == attr_indent and ":" in stripped:
                k, v = stripped.split(":", 1)
                packages[current_pkg][k.strip()] = v.strip().strip("\"'")

    dep_counts: Counter[str] = Counter()
    source_counts: Counter[str] = Counter()
    for info in packages.values():
        dep_counts[info.get("dependency", "unknown")] += 1
        source_counts[info.get("source", "unknown")] += 1

    return {
        "total_packages_count": len(packages),
        "direct_main_count": dep_counts.get("direct main", 0),
        "direct_dev_count": dep_counts.get("direct dev", 0),
        "direct_overridden_count": dep_counts.get("direct overridden", 0),
        "transitive_count": dep_counts.get("transitive", 0),
        "dependency_breakdown": dict(sorted(dep_counts.items())),
        "source_breakdown": dict(sorted(source_counts.items())),
    }


def collect_dependency_metrics(repo_root: Path) -> Dict[str, Any]:
    """Collect dependency counts from pubspec.yaml and pubspec.lock."""
    pubspec_path = repo_root / "pubspec.yaml"
    lock_path = repo_root / "pubspec.lock"

    yaml_sections = (
        parse_pubspec_yaml_sections(pubspec_path.read_text(encoding="utf-8"))
        if pubspec_path.is_file()
        else {"dependencies": [], "dev_dependencies": [], "dependency_overrides": []}
    )
    lock_metrics = (
        parse_pubspec_lock(lock_path.read_text(encoding="utf-8"))
        if lock_path.is_file()
        else {
            "total_packages_count": 0,
            "direct_main_count": 0,
            "direct_dev_count": 0,
            "direct_overridden_count": 0,
            "transitive_count": 0,
            "dependency_breakdown": {},
            "source_breakdown": {},
        }
    )

    return {
        "pubspec": {
            "direct_dependencies_count": len(yaml_sections["dependencies"]),
            "dev_dependencies_count": len(yaml_sections["dev_dependencies"]),
            "dependency_overrides_count": len(yaml_sections["dependency_overrides"]),
            "direct_dependencies": yaml_sections["dependencies"],
            "dev_dependencies": yaml_sections["dev_dependencies"],
            "dependency_overrides": yaml_sections["dependency_overrides"],
        },
        "lockfile": lock_metrics,
    }


def collect_asset_metrics(repo_root: Path) -> Dict[str, Any]:
    """Collect assets/ byte/MB/MiB totals, subdir breakdowns, and per-file Lottie bytes."""
    assets_dir = repo_root / "assets"
    if not assets_dir.is_dir():
        return {
            "total_files": 0,
            "total_bytes": 0,
            "total_mb": 0.0,
            "total_mib": 0.0,
            "by_subdir": {},
            "lottie_files": [],
        }

    total_files = 0
    total_bytes = 0
    subdir_acc: Dict[str, Tuple[int, int]] = {}
    lottie_files: List[Dict[str, Any]] = []

    for path in sorted(assets_dir.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        size = path.stat().st_size
        rel = path.relative_to(assets_dir)
        subdir_key = (
            f"assets/{rel.parts[0]}" if len(rel.parts) > 1 else "assets/(root)"
        )
        prev_count, prev_bytes = subdir_acc.get(subdir_key, (0, 0))
        subdir_acc[subdir_key] = (prev_count + 1, prev_bytes + size)

        total_files += 1
        total_bytes += size

        if len(rel.parts) >= 2 and rel.parts[0] == "lottie":
            lottie_files.append(
                {
                    "name": path.name,
                    "rel_path": f"assets/{rel.as_posix()}",
                    **size_dict(size),
                }
            )

    lottie_files.sort(key=lambda item: (-item["bytes"], item["name"]))
    by_subdir: Dict[str, Dict[str, Any]] = {}
    for key, (count, sz) in sorted(
        subdir_acc.items(), key=lambda kv: (-kv[1][1], kv[0])
    ):
        by_subdir[key] = {
            "file_count": count,
            **size_dict(sz),
        }

    return {
        "total_files": total_files,
        "total_bytes": total_bytes,
        "total_mb": bytes_to_mb(total_bytes),
        "total_mib": bytes_to_mib(total_bytes),
        "by_subdir": by_subdir,
        "lottie_files": lottie_files,
    }


def _collect_flutter_version() -> Dict[str, Any]:
    raw_machine = _run_cmd(
        ["flutter", "--version", "--machine", "--suppress-analytics"], timeout=20
    )
    if raw_machine:
        start = raw_machine.find("{")
        end = raw_machine.rfind("}")
        if start >= 0 and end > start:
            try:
                parsed = json.loads(raw_machine[start : end + 1])
                if isinstance(parsed, dict):
                    return {
                        "version": parsed.get("frameworkVersion")
                        or parsed.get("flutterVersion"),
                        "channel": parsed.get("channel"),
                        "framework_revision": parsed.get("frameworkRevision"),
                        "engine_revision": parsed.get("engineRevision"),
                        "dart_sdk_version": parsed.get("dartSdkVersion"),
                        "devtools_version": parsed.get("devToolsVersion"),
                    }
            except json.JSONDecodeError:
                pass

    raw_text = _run_cmd(["flutter", "--version", "--suppress-analytics"], timeout=20)
    if not raw_text:
        return {"version": None}

    info: Dict[str, Any] = {"raw": raw_text}
    for line in raw_text.splitlines():
        s = line.strip()
        if s.startswith("Flutter "):
            m = re.match(r"Flutter\s+([^\s•]+).*?channel\s+([^\s•]+)", s)
            if m:
                info["version"] = m.group(1)
                info["channel"] = m.group(2)
            else:
                info["version"] = s
        elif s.startswith("Framework "):
            m = re.search(r"revision\s+([0-9a-fA-F]+)", s)
            if m:
                info["framework_revision"] = m.group(1)
        elif s.startswith("Tools "):
            m = re.search(r"Dart\s+([^\s•]+)", s)
            if m:
                info["dart_sdk_version"] = m.group(1)
    return info


def collect_environment_metadata(
    repo_root: Path, *, include_toolchain: bool = True
) -> Dict[str, Any]:
    """Collect OS/kernel, CPU, RAM, Flutter/Dart toolchain, git commit/branch, and timestamp."""
    system = platform.system()
    os_info: Dict[str, Any] = {
        "system": system,
        "release": platform.release(),
        "version": platform.version(),
        "machine": platform.machine(),
    }
    if system == "Darwin":
        os_info["macos_product_version"] = _run_cmd(["sw_vers", "-productVersion"])
        os_info["macos_build_version"] = _run_cmd(["sw_vers", "-buildVersion"])

    cpu_model: Optional[str] = None
    cpu_cores: Optional[int] = os.cpu_count()
    ram_bytes: Optional[int] = None

    if system == "Darwin":
        cpu_model = _run_cmd(["sysctl", "-n", "machdep.cpu.brand_string"])
        ncpu_str = _run_cmd(["sysctl", "-n", "hw.ncpu"])
        if ncpu_str and ncpu_str.isdigit():
            cpu_cores = int(ncpu_str)
        mem_str = _run_cmd(["sysctl", "-n", "hw.memsize"])
        if mem_str and mem_str.isdigit():
            ram_bytes = int(mem_str)
    elif system == "Linux":
        cpuinfo = Path("/proc/cpuinfo")
        if cpuinfo.is_file():
            for line in cpuinfo.read_text(encoding="utf-8", errors="ignore").splitlines():
                if line.lower().startswith("model name"):
                    cpu_model = line.split(":", 1)[1].strip()
                    break
        meminfo = Path("/proc/meminfo")
        if meminfo.is_file():
            for line in meminfo.read_text(encoding="utf-8", errors="ignore").splitlines():
                if line.startswith("MemTotal:"):
                    parts = line.split()
                    if len(parts) >= 2 and parts[1].isdigit():
                        ram_bytes = int(parts[1]) * 1024
                    break

    if not cpu_model:
        cpu_model = platform.processor() or platform.machine()

    ram_gib = (
        round(ram_bytes / (1024.0 ** 3), 2) if ram_bytes is not None else None
    )

    git_commit = _run_cmd(["git", "rev-parse", "HEAD"], cwd=repo_root)
    git_short = _run_cmd(["git", "rev-parse", "--short", "HEAD"], cwd=repo_root)
    git_branch = _run_cmd(
        ["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd=repo_root
    )
    git_status = _run_cmd(["git", "status", "--porcelain"], cwd=repo_root)

    flutter_info: Optional[Dict[str, Any]] = None
    dart_version: Optional[str] = None
    if include_toolchain:
        flutter_info = _collect_flutter_version()
        dart_version = _run_cmd(["dart", "--version"], timeout=15)

    return {
        "timestamp_utc": dt.datetime.now(dt.timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "git": {
            "commit": git_commit,
            "short_commit": git_short,
            "branch": git_branch,
            "dirty": bool(git_status) if git_status is not None else None,
        },
        "os": os_info,
        "hardware": {
            "cpu_model": cpu_model,
            "cpu_cores": cpu_cores,
            "ram_bytes": ram_bytes,
            "ram_gib": ram_gib,
        },
        "toolchain": {
            "flutter": flutter_info,
            "dart_version": dart_version,
            "python_version": platform.python_version(),
        },
    }


def collect_codebase_metrics(
    repo_root: Path,
    *,
    app_path: Optional[Path] = None,
    auto_app_path: bool = False,
    include_toolchain: bool = True,
) -> Dict[str, Any]:
    """Collect the complete codebase metrics JSON structure."""
    resolved_app: Optional[Path] = None
    if app_path is not None:
        resolved_app = app_path.resolve()
    elif auto_app_path:
        default_app = repo_root / DEFAULT_RELEASE_APP_REL
        if default_app.is_dir():
            resolved_app = default_app.resolve()

    app_bundle = (
        measure_macos_app_bundle(resolved_app, repo_root=repo_root)
        if resolved_app is not None
        else None
    )

    return {
        "schema_version": SCHEMA_VERSION,
        "environment": collect_environment_metadata(
            repo_root, include_toolchain=include_toolchain
        ),
        "dart": collect_dart_metrics(repo_root),
        "dependencies": collect_dependency_metrics(repo_root),
        "assets": collect_asset_metrics(repo_root),
        "app_bundle": app_bundle,
    }


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Compute reproducible Syrius codebase, asset, dependency, and bundle metrics."
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=None,
        help="Path to the repository root (auto-detected if omitted).",
    )
    parser.add_argument(
        "--app-path",
        type=Path,
        default=None,
        help="Optional path to a built macOS .app bundle to measure bundle & font sizes.",
    )
    parser.add_argument(
        "--auto-app-path",
        action="store_true",
        help="Automatically measure default Release .app bundle if present on disk.",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
        help="Optional file path to write JSON output.",
    )
    parser.add_argument(
        "--skip-toolchain",
        action="store_true",
        help="Skip invoking `flutter --version` and `dart --version`.",
    )
    parser.add_argument(
        "--compact",
        action="store_true",
        help="Emit compact single-line JSON instead of indented JSON.",
    )
    parser.add_argument(
        "--quiet",
        action="store_true",
        help="Do not print JSON to stdout (useful with --out).",
    )
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)
    repo_root = args.repo_root.resolve() if args.repo_root else find_repo_root()

    if args.app_path is not None and not args.app_path.exists():
        print(
            f"ERROR: --app-path does not exist: {args.app_path}",
            file=sys.stderr,
        )
        return 2

    metrics = collect_codebase_metrics(
        repo_root,
        app_path=args.app_path,
        auto_app_path=args.auto_app_path,
        include_toolchain=not args.skip_toolchain,
    )

    encoded = json.dumps(
        metrics,
        indent=None if args.compact else 2,
        sort_keys=False,
    )

    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(encoded + "\n", encoding="utf-8")

    if not args.quiet:
        print(encoded)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
