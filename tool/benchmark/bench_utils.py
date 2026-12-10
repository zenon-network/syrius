#!/usr/bin/env python3
"""Shared stdlib-only utilities for Syrius performance & codebase benchmarks."""

from __future__ import annotations

import json
import math
import os
import re
import statistics
import struct
import zlib
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple, Union

PERF_PREFIX = "[SYRIUS_PERF]"
BENCH_JSON_PREFIX = "[BENCH_JSON]"

_FONT_EXTENSIONS = frozenset({".ttf", ".otf", ".woff", ".woff2"})

_TIME_REAL_RE = re.compile(
    r"^\s*([0-9]+(?:\.[0-9]+)?)\s+real\s+([0-9]+(?:\.[0-9]+)?)\s+user\s+([0-9]+(?:\.[0-9]+)?)\s+sys\s*$"
)
_MACOS_METRIC_PATTERNS: Dict[str, re.Pattern[str]] = {
    "max_rss_bytes": re.compile(r"^\s*(\d+)\s+maximum resident set size\b"),
    "peak_memory_footprint_bytes": re.compile(r"^\s*(\d+)\s+peak memory footprint\b"),
    "page_reclaims": re.compile(r"^\s*(\d+)\s+page reclaims\b"),
    "page_faults": re.compile(r"^\s*(\d+)\s+page faults\b"),
    "voluntary_context_switches": re.compile(
        r"^\s*(\d+)\s+voluntary context switches\b"
    ),
    "involuntary_context_switches": re.compile(
        r"^\s*(\d+)\s+involuntary context switches\b"
    ),
}
_LINUX_MAX_RSS_KB_RE = re.compile(
    r"^\s*Maximum resident set size \(kbytes\):\s*(\d+)\s*$"
)


def find_repo_root(start: Optional[Path] = None) -> Path:
    """Locate the repository root containing pubspec.yaml."""
    candidate = (start or Path(__file__)).resolve()
    if candidate.is_file():
        candidate = candidate.parent
    for parent in (candidate, *candidate.parents):
        if (parent / "pubspec.yaml").is_file():
            return parent
    return Path.cwd().resolve()


def to_repo_relative_path(
    path: Path,
    repo_root: Optional[Path] = None,
) -> str:
    """Return a repo-relative POSIX path without leaking host-absolute prefixes."""
    resolved = path.resolve()
    if repo_root is not None:
        try:
            return resolved.relative_to(repo_root.resolve()).as_posix()
        except ValueError:
            pass
    return resolved.name


def encode_hive_frame(key: Union[int, str], value: Union[str, bool]) -> bytes:
    """Encode a single unencrypted Hive binary frame (key + value + CRC32)."""
    body = bytearray()
    if isinstance(key, bool):
        raise TypeError("Hive frame key cannot be bool")
    if isinstance(key, int):
        if key < 0 or key > 0xFFFFFFFF:
            raise ValueError(f"Hive int key out of uint32 range: {key}")
        body.append(0)  # FrameKeyType.uintT
        body.extend(struct.pack("<I", key))
    elif isinstance(key, str):
        key_bytes = key.encode("utf-8")
        if len(key_bytes) > 0xFF:
            raise ValueError("Hive string key exceeds 255 UTF-8 bytes")
        body.append(1)  # FrameKeyType.utf8StringT
        body.append(len(key_bytes))
        body.extend(key_bytes)
    else:
        raise TypeError(f"Unsupported Hive key type: {type(key).__name__}")

    if isinstance(value, bool):
        body.append(3)  # FrameValueType.boolT
        body.append(1 if value else 0)
    elif isinstance(value, str):
        val_bytes = value.encode("utf-8")
        body.append(4)  # FrameValueType.stringT
        body.extend(struct.pack("<I", len(val_bytes)))
        body.extend(val_bytes)
    else:
        raise TypeError(f"Unsupported Hive value type: {type(value).__name__}")

    frame_length = 4 + len(body) + 4
    prefix_and_body = struct.pack("<I", frame_length) + bytes(body)
    crc = zlib.crc32(prefix_and_body) & 0xFFFFFFFF
    return prefix_and_body + struct.pack("<I", crc)


def write_hive_box(
    box_path: Path,
    entries: Sequence[Tuple[Union[int, str], Union[str, bool]]],
) -> None:
    """Write a valid unencrypted Hive `.hive` box file from `(key, value)` pairs."""
    box_path.parent.mkdir(parents=True, exist_ok=True)
    payload = b"".join(encode_hive_frame(k, v) for k, v in entries)
    box_path.write_bytes(payload)


def bytes_to_mb(num_bytes: int, decimals: int = 3) -> float:
    """Convert bytes to SI megabytes (1,000,000 bytes)."""
    return round(num_bytes / 1_000_000.0, decimals)


def bytes_to_mib(num_bytes: int, decimals: int = 3) -> float:
    """Convert bytes to binary mebibytes (1,048,576 bytes)."""
    return round(num_bytes / (1024.0 * 1024.0), decimals)


def size_dict(num_bytes: int) -> Dict[str, Any]:
    """Return exact bytes alongside SI MB and binary MiB."""
    return {
        "bytes": int(num_bytes),
        "mb": bytes_to_mb(num_bytes),
        "mib": bytes_to_mib(num_bytes),
    }


def percentile(sorted_values: Sequence[float], pct: float) -> float:
    """Compute linear-interpolated percentile (0..100) on a non-empty sorted sequence."""
    if not sorted_values:
        raise ValueError("Cannot compute percentile of an empty sequence.")
    if pct <= 0:
        return float(sorted_values[0])
    if pct >= 100:
        return float(sorted_values[-1])
    n = len(sorted_values)
    if n == 1:
        return float(sorted_values[0])
    idx = (n - 1) * (pct / 100.0)
    lo = int(math.floor(idx))
    hi = int(math.ceil(idx))
    if lo == hi:
        return float(sorted_values[lo])
    frac = idx - lo
    return float(sorted_values[lo] + (sorted_values[hi] - sorted_values[lo]) * frac)


def compute_stats(
    samples: Sequence[float], *, decimals: int = 3
) -> Dict[str, Any]:
    """Compute median, p95, min, max, mean, stdev, count, and rounded raw samples."""
    values = [float(v) for v in samples]
    if not values:
        raise ValueError("Cannot compute stats for an empty sample list.")
    ordered = sorted(values)
    med = percentile(ordered, 50.0)
    p95 = percentile(ordered, 95.0)
    mean = statistics.fmean(ordered)
    stdev = statistics.stdev(ordered) if len(ordered) >= 2 else 0.0
    return {
        "n": len(values),
        "median": round(med, decimals),
        "p95": round(p95, decimals),
        "min": round(ordered[0], decimals),
        "max": round(ordered[-1], decimals),
        "mean": round(mean, decimals),
        "stdev": round(stdev, decimals),
        "samples": [round(v, decimals) for v in values],
    }


def parse_time_l_output(text: str) -> Dict[str, Any]:
    """Parse macOS `/usr/bin/time -l` (or Linux `time -v` fallback) stderr output."""
    parsed: Dict[str, Any] = {}
    for line in text.splitlines():
        real_match = _TIME_REAL_RE.match(line)
        if real_match:
            parsed["real_s"] = float(real_match.group(1))
            parsed["user_s"] = float(real_match.group(2))
            parsed["sys_s"] = float(real_match.group(3))
            continue

        matched_macos = False
        for key, pattern in _MACOS_METRIC_PATTERNS.items():
            m = pattern.match(line)
            if m:
                parsed[key] = int(m.group(1))
                matched_macos = True
                break
        if matched_macos:
            continue

        linux_match = _LINUX_MAX_RSS_KB_RE.match(line)
        if linux_match and "max_rss_bytes" not in parsed:
            parsed["max_rss_bytes"] = int(linux_match.group(1)) * 1024

    if "max_rss_bytes" in parsed:
        rss_bytes = int(parsed["max_rss_bytes"])
        parsed["peak_rss_mib"] = bytes_to_mib(rss_bytes, decimals=3)
        parsed["peak_rss_si_mb"] = bytes_to_mb(rss_bytes, decimals=3)

    if "peak_memory_footprint_bytes" in parsed:
        fp_bytes = int(parsed["peak_memory_footprint_bytes"])
        parsed["peak_memory_footprint_mib"] = bytes_to_mib(fp_bytes, decimals=3)
        parsed["peak_memory_footprint_si_mb"] = bytes_to_mb(fp_bytes, decimals=3)

    return parsed


def _coerce_us(record: Dict[str, Any], us_keys: Sequence[str], ms_keys: Sequence[str]) -> Optional[float]:
    for key in us_keys:
        if key in record and record[key] is not None:
            try:
                return float(record[key])
            except (TypeError, ValueError):
                return None
    for key in ms_keys:
        if key in record and record[key] is not None:
            try:
                return float(record[key]) * 1000.0
            except (TypeError, ValueError):
                return None
    return None


def parse_syrius_perf_lines(text: str) -> Dict[str, Any]:
    """Extract `[SYRIUS_PERF] {...}` JSON spans and milestones from process output."""
    events: List[Dict[str, Any]] = []
    milestones_us: Dict[str, float] = {}
    spans_us: Dict[str, float] = {}
    span_starts_us: Dict[str, float] = {}
    span_counts: Dict[str, int] = {}
    parse_errors = 0

    for raw_line in text.splitlines():
        idx = raw_line.find(PERF_PREFIX)
        if idx < 0:
            continue
        payload = raw_line[idx + len(PERF_PREFIX) :].strip()
        if not payload:
            continue
        try:
            obj = json.loads(payload)
        except json.JSONDecodeError:
            parse_errors += 1
            continue
        if not isinstance(obj, dict):
            parse_errors += 1
            continue

        events.append(obj)
        ev_type = str(obj.get("type", "")).lower().strip()
        name = obj.get("name") or obj.get("span") or obj.get("milestone")
        if not isinstance(name, str) or not name.strip():
            continue
        name = name.strip()

        dur_us = _coerce_us(obj, ("dur_us", "duration_us"), ("dur_ms", "duration_ms"))
        t_us = _coerce_us(obj, ("t_us", "elapsed_us", "end_us"), ("t_ms", "elapsed_ms", "end_ms"))
        start_us = _coerce_us(obj, ("start_us",), ("start_ms",))

        is_span = ev_type == "span" or ("span" in obj and dur_us is not None) or (
            ev_type == "" and dur_us is not None
        )
        is_milestone = ev_type == "milestone" or (
            "milestone" in obj and not is_span
        ) or (ev_type == "" and not is_span and t_us is not None)

        if is_span and dur_us is not None:
            spans_us[name] = spans_us.get(name, 0.0) + dur_us
            span_counts[name] = span_counts.get(name, 0) + 1
            if name not in span_starts_us:
                if start_us is not None:
                    span_starts_us[name] = start_us
                elif t_us is not None:
                    span_starts_us[name] = max(0.0, t_us - dur_us)
        elif is_milestone and t_us is not None:
            if name not in milestones_us:
                milestones_us[name] = t_us

    milestones_ms = {k: round(v / 1000.0, 3) for k, v in milestones_us.items()}
    spans_ms = {k: round(v / 1000.0, 3) for k, v in spans_us.items()}
    span_starts_ms = {k: round(v / 1000.0, 3) for k, v in span_starts_us.items()}

    derived_ms: Dict[str, float] = {}
    base_ms = milestones_ms.get("main_start", 0.0)
    for target in ("run_app", "first_frame", "splash_done", "access_ready", "lock_ready", "dashboard_first_frame"):
        if target in milestones_ms:
            derived_ms[f"main_to_{target}"] = round(milestones_ms[target] - base_ms, 3)
    if "run_app" in milestones_ms and "first_frame" in milestones_ms:
        derived_ms["run_app_to_first_frame"] = round(
            milestones_ms["first_frame"] - milestones_ms["run_app"], 3
        )
    if "first_frame" in milestones_ms and "access_ready" in milestones_ms:
        derived_ms["first_frame_to_access_ready"] = round(
            milestones_ms["access_ready"] - milestones_ms["first_frame"], 3
        )
    if "first_frame" in milestones_ms and "lock_ready" in milestones_ms:
        derived_ms["first_frame_to_lock_ready"] = round(
            milestones_ms["lock_ready"] - milestones_ms["first_frame"], 3
        )

    intro_wait_ms = spans_ms.get("splash_intro_wait")
    if intro_wait_ms is not None:
        if "main_to_access_ready" in derived_ms:
            net_access = round(
                max(0.0, derived_ms["main_to_access_ready"] - intro_wait_ms), 3
            )
            derived_ms["net_main_to_access_ready"] = net_access
            derived_ms["net_cold_start_ms"] = net_access
        if "main_to_lock_ready" in derived_ms:
            net_lock = round(
                max(0.0, derived_ms["main_to_lock_ready"] - intro_wait_ms), 3
            )
            derived_ms["net_main_to_lock_ready"] = net_lock
            if "net_cold_start_ms" not in derived_ms:
                derived_ms["net_cold_start_ms"] = net_lock

    return {
        "events": events,
        "event_count": len(events),
        "parse_errors": parse_errors,
        "milestones_us": milestones_us,
        "milestones_ms": milestones_ms,
        "spans_us": spans_us,
        "spans_ms": spans_ms,
        "span_starts_ms": span_starts_ms,
        "span_counts": span_counts,
        "derived_ms": derived_ms,
    }


def parse_bench_json_lines(text: str) -> Tuple[List[Dict[str, Any]], int]:
    """Extract all `[BENCH_JSON] {...}` JSON objects from test runner output."""
    records: List[Dict[str, Any]] = []
    parse_errors = 0
    for raw_line in text.splitlines():
        idx = raw_line.find(BENCH_JSON_PREFIX)
        if idx < 0:
            continue
        payload = raw_line[idx + len(BENCH_JSON_PREFIX) :].strip()
        if not payload:
            continue
        try:
            obj = json.loads(payload)
        except json.JSONDecodeError:
            parse_errors += 1
            continue
        if isinstance(obj, dict):
            records.append(obj)
        else:
            parse_errors += 1
    return records, parse_errors


def _deep_merge(target: Dict[str, Any], source: Dict[str, Any]) -> Dict[str, Any]:
    for key, val in source.items():
        if (
            key in target
            and isinstance(target[key], dict)
            and isinstance(val, dict)
        ):
            _deep_merge(target[key], val)
        else:
            target[key] = val
    return target


def merge_bench_json_records(records: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
    """Merge one or more `[BENCH_JSON]` payloads into a unified suite dictionary."""
    if not records:
        return {}
    if len(records) == 1:
        return dict(records[0])

    merged: Dict[str, Any] = {}
    scenarios: Dict[str, Any] = {}
    for idx, rec in enumerate(records):
        label = rec.get("scenario") or rec.get("benchmark") or rec.get("name")
        if isinstance(label, str) and label.strip():
            scenarios[label.strip()] = rec
        else:
            _deep_merge(merged, rec)
    if scenarios:
        merged["scenarios"] = scenarios
    if not merged:
        merged["records"] = list(records)
    return merged


def _walk_unique_regular_files(root: Path) -> Tuple[int, int]:
    """Return (file_count, total_bytes) for unique non-symlink files under root."""
    seen_inodes: set[Tuple[int, int]] = set()
    file_count = 0
    total_bytes = 0
    for dirpath, _dirnames, filenames in os.walk(root, followlinks=False):
        base = Path(dirpath)
        for fname in filenames:
            fpath = base / fname
            if fpath.is_symlink():
                continue
            try:
                st = fpath.lstat()
            except OSError:
                continue
            inode_key = (st.st_dev, st.st_ino)
            if inode_key in seen_inodes:
                continue
            seen_inodes.add(inode_key)
            file_count += 1
            total_bytes += st.st_size
    return file_count, total_bytes


def _locate_flutter_assets_dir(app_path: Path) -> Optional[Path]:
    candidates = [
        app_path / "Contents" / "Frameworks" / "App.framework" / "Versions" / "A" / "Resources" / "flutter_assets",
        app_path / "Contents" / "Frameworks" / "App.framework" / "Resources" / "flutter_assets",
        app_path / "Contents" / "Resources" / "flutter_assets",
    ]
    for cand in candidates:
        if cand.exists():
            resolved = cand.resolve()
            if resolved.is_dir():
                return resolved
    # Fallback search without following symlink cycles
    for dirpath, dirnames, _filenames in os.walk(app_path, followlinks=False):
        if "flutter_assets" in dirnames:
            found = (Path(dirpath) / "flutter_assets").resolve()
            if found.is_dir():
                return found
    return None


def measure_macos_app_bundle(
    app_path: Path,
    *,
    repo_root: Optional[Path] = None,
) -> Dict[str, Any]:
    """Measure total macOS .app size, flutter_assets size, and flutter_vector_icons fonts."""
    resolved_app = app_path.resolve()
    app_rel = to_repo_relative_path(resolved_app, repo_root)
    if not resolved_app.exists() or not resolved_app.is_dir():
        return {
            "path": app_rel,
            "exists": False,
        }

    total_files, total_bytes = _walk_unique_regular_files(resolved_app)
    result: Dict[str, Any] = {
        "path": app_rel,
        "exists": True,
        "file_count": total_files,
        "total_bytes": total_bytes,
        "total_mb": bytes_to_mb(total_bytes),
        "total_mib": bytes_to_mib(total_bytes),
    }

    flutter_assets_dir = _locate_flutter_assets_dir(resolved_app)
    if flutter_assets_dir is not None:
        fa_files, fa_bytes = _walk_unique_regular_files(flutter_assets_dir)
        try:
            fa_rel = (
                flutter_assets_dir.relative_to(repo_root.resolve()).as_posix()
                if repo_root is not None
                else flutter_assets_dir.relative_to(resolved_app).as_posix()
            )
        except ValueError:
            try:
                fa_rel = flutter_assets_dir.relative_to(resolved_app).as_posix()
            except ValueError:
                fa_rel = flutter_assets_dir.name
        result["flutter_assets"] = {
            "path": fa_rel,
            "file_count": fa_files,
            **size_dict(fa_bytes),
        }

        fvi_dir = flutter_assets_dir / "packages" / "flutter_vector_icons"
        font_entries: List[Dict[str, Any]] = []
        font_bytes = 0
        if fvi_dir.is_dir():
            for dirpath, _dirnames, filenames in os.walk(fvi_dir, followlinks=False):
                base = Path(dirpath)
                for fname in sorted(filenames):
                    fpath = base / fname
                    if fpath.is_symlink():
                        continue
                    if fpath.suffix.lower() not in _FONT_EXTENSIONS:
                        continue
                    try:
                        sz = fpath.lstat().st_size
                    except OSError:
                        continue
                    font_bytes += sz
                    font_entries.append(
                        {
                            "name": fname,
                            "rel_path": fpath.relative_to(flutter_assets_dir).as_posix(),
                            **size_dict(sz),
                        }
                    )
        font_entries.sort(key=lambda item: (-item["bytes"], item["name"]))
        result["flutter_vector_icons_fonts"] = {
            "present": fvi_dir.is_dir() and len(font_entries) > 0,
            "file_count": len(font_entries),
            **size_dict(font_bytes),
            "files": font_entries,
        }
    else:
        result["flutter_assets"] = None
        result["flutter_vector_icons_fonts"] = {
            "present": False,
            "file_count": 0,
            **size_dict(0),
            "files": [],
        }

    return result


def iter_non_empty_lines(text: str) -> Iterable[str]:
    for line in text.splitlines():
        stripped = line.strip()
        if stripped:
            yield stripped
