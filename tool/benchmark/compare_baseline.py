#!/usr/bin/env python3
"""Render Performance Delta, Codebase Trimming, and detailed Markdown benchmark reports."""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))


def _load_json(path: Path) -> Dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError(f"Expected JSON object in {path}, got {type(data).__name__}")
    return data


def _dig(obj: Any, *path: str) -> Any:
    cur = obj
    for key in path:
        if not isinstance(cur, dict) or key not in cur:
            return None
        cur = cur[key]
    return cur


def _first_present(mapping: Any, *keys: str) -> Any:
    if not isinstance(mapping, dict):
        return None
    for key in keys:
        if key in mapping and mapping[key] is not None:
            return mapping[key]
    return None


def _first_number(*candidates: Any) -> Optional[float]:
    for cand in candidates:
        if isinstance(cand, bool):
            continue
        if isinstance(cand, (int, float)):
            return float(cand)
        if isinstance(cand, dict):
            for stat_key in ("median", "p50", "value", "mean"):
                val = cand.get(stat_key)
                if isinstance(val, (int, float)) and not isinstance(val, bool):
                    return float(val)
    return None


def _as_stat_value(obj: Any, stat: str = "median") -> Optional[float]:
    if isinstance(obj, bool) or obj is None:
        return None
    if isinstance(obj, (int, float)):
        return float(obj)
    if isinstance(obj, dict):
        aliases = {
            "median": ("median", "p50", "median_ms", "p50_ms"),
            "p95": ("p95", "p95_ms"),
            "min": ("min", "min_ms"),
            "max": ("max", "max_ms"),
            "mean": ("mean", "avg", "mean_ms"),
        }.get(stat, (stat,))
        for key in aliases:
            val = obj.get(key)
            if isinstance(val, (int, float)) and not isinstance(val, bool):
                return float(val)
    return None


def _codebase_section(snap: Optional[Dict[str, Any]]) -> Dict[str, Any]:
    if not snap:
        return {}
    if isinstance(snap.get("codebase_metrics"), dict):
        return snap["codebase_metrics"]
    if "dart" in snap or "assets" in snap or "dependencies" in snap:
        return snap
    return {}


def _cold_start_section(
    snap: Optional[Dict[str, Any]],
    *,
    section_key: str = "cold_start",
) -> Dict[str, Any]:
    if not snap:
        return {}
    if isinstance(snap.get(section_key), dict):
        sec = snap[section_key]
        if sec.get("status") == "skipped":
            return {}
        return sec
    if section_key == "cold_start" and "summary" in snap and "runs" in snap:
        return snap
    return {}


def _bench_data(snap: Optional[Dict[str, Any]], suite_key: str) -> Dict[str, Any]:
    if not snap:
        return {}
    benchmarks = snap.get("benchmarks")
    if not isinstance(benchmarks, dict):
        return {}
    suite = benchmarks.get(suite_key)
    if not isinstance(suite, dict):
        return {}
    data = suite.get("data")
    if isinstance(data, dict):
        return data
    return {}


def _find_node_by_aliases(root: Any, aliases: Sequence[str]) -> Optional[Any]:
    """Breadth-first lookup honoring alias priority order at each dict level."""
    if not isinstance(root, dict):
        return None
    norm_aliases = [a.lower().replace("-", "_").replace(" ", "_") for a in aliases]
    queue: List[Dict[str, Any]] = [root]
    visited: set[int] = set()
    while queue:
        cur = queue.pop(0)
        obj_id = id(cur)
        if obj_id in visited:
            continue
        visited.add(obj_id)
        norm_map = {
            str(k).lower().replace("-", "_").replace(" ", "_"): v
            for k, v in cur.items()
        }
        for alias in norm_aliases:
            if alias in norm_map:
                return norm_map[alias]
        for v in cur.values():
            if isinstance(v, dict):
                queue.append(v)
    return None


def _extract_cold_milestone(
    snap: Optional[Dict[str, Any]],
    milestone: str,
    stat: str = "median",
    *,
    section_key: str = "cold_start",
) -> Optional[float]:
    cs = _cold_start_section(snap, section_key=section_key)
    summary = cs.get("summary")
    if not isinstance(summary, dict):
        return None
    val = _as_stat_value(_dig(summary, "derived_ms", f"main_to_{milestone}"), stat)
    if val is not None:
        return val
    return _as_stat_value(_dig(summary, "milestones_ms", milestone), stat)


def _extract_cold_net(
    snap: Optional[Dict[str, Any]],
    milestone: str,
    stat: str = "median",
    *,
    section_key: str = "cold_start",
) -> Optional[float]:
    cs = _cold_start_section(snap, section_key=section_key)
    summary = cs.get("summary")
    if not isinstance(summary, dict):
        return None
    for candidate in (
        _dig(summary, "derived_ms", f"net_main_to_{milestone}"),
        _dig(summary, "derived_ms", "net_cold_start_ms"),
        summary.get("net_cold_start_ms"),
    ):
        val = _as_stat_value(candidate, stat)
        if val is not None:
            return val
    gross = _extract_cold_milestone(
        snap, milestone, stat, section_key=section_key
    )
    if gross is not None:
        intro = _extract_cold_span(
            snap, "splash_intro_wait", stat, section_key=section_key
        )
        return round(max(0.0, gross - (intro or 0.0)), 3)
    return None


def _extract_cold_span(
    snap: Optional[Dict[str, Any]],
    span: str,
    stat: str = "median",
    *,
    section_key: str = "cold_start",
) -> Optional[float]:
    cs = _cold_start_section(snap, section_key=section_key)
    return _as_stat_value(_dig(cs, "summary", "spans_ms", span), stat)


def _extract_cold_wall(
    snap: Optional[Dict[str, Any]],
    stat: str = "median",
    *,
    section_key: str = "cold_start",
) -> Optional[float]:
    cs = _cold_start_section(snap, section_key=section_key)
    return _as_stat_value(_dig(cs, "summary", "wall_clock_ms"), stat)


def _extract_cold_rss(
    snap: Optional[Dict[str, Any]],
    stat: str = "median",
    *,
    section_key: str = "cold_start",
) -> Optional[float]:
    cs = _cold_start_section(snap, section_key=section_key)
    summary = cs.get("summary")
    if not isinstance(summary, dict):
        return None
    return _as_stat_value(
        _first_present(summary, "peak_rss_mib", "peak_rss_mb"), stat
    )


def _extract_cold_footprint(
    snap: Optional[Dict[str, Any]],
    stat: str = "median",
    *,
    section_key: str = "cold_start",
) -> Optional[float]:
    cs = _cold_start_section(snap, section_key=section_key)
    summary = cs.get("summary")
    if not isinstance(summary, dict):
        return None
    return _as_stat_value(
        _first_present(
            summary, "peak_memory_footprint_mib", "peak_memory_footprint_mb"
        ),
        stat,
    )


def _extract_bundle_metric(
    snap: Optional[Dict[str, Any]], metric: str
) -> Optional[float]:
    cb = _codebase_section(snap)
    cs = _cold_start_section(snap)
    bundle = cb.get("app_bundle") or cs.get("bundle")
    if not isinstance(bundle, dict) or not bundle.get("exists", True):
        return None
    if metric == "total_mib":
        return _first_number(
            bundle.get("total_mib"),
            cs.get("bundle_size_mib"),
            cs.get("bundle_size_mb"),
        )
    if metric == "flutter_assets_mib":
        return _first_number(_dig(bundle, "flutter_assets", "mib"))
    if metric == "flutter_vector_icons_mib":
        return _first_number(_dig(bundle, "flutter_vector_icons_fonts", "mib"))
    return None


def _extract_rpc_s1(
    snap: Optional[Dict[str, Any]],
    n_addrs: int,
    field_aliases: Sequence[str],
    stat: str = "median",
) -> Optional[float]:
    data = _bench_data(snap, "rpc")
    if not data:
        return None
    s1 = _find_node_by_aliases(
        data, ("s1_post_unlock", "s1", "post_unlock", "post_unlock_dashboard")
    )
    n_keys = (f"n{n_addrs}", f"s1_n{n_addrs}", f"n_{n_addrs}", str(n_addrs))
    target_node = _find_node_by_aliases(s1, n_keys) if isinstance(s1, dict) else None
    if target_node is None:
        target_node = _find_node_by_aliases(data, (f"s1_n{n_addrs}", f"s1_n_{n_addrs}"))
    if not isinstance(target_node, dict):
        return None
    return _as_stat_value(_find_node_by_aliases(target_node, field_aliases), stat)


def _extract_rpc_scenario(
    snap: Optional[Dict[str, Any]],
    scenario_aliases: Sequence[str],
    field_aliases: Sequence[str],
    stat: str = "median",
) -> Optional[float]:
    data = _bench_data(snap, "rpc")
    if not data:
        return None
    node = _find_node_by_aliases(data, scenario_aliases)
    if not isinstance(node, dict):
        return None
    return _as_stat_value(_find_node_by_aliases(node, field_aliases), stat)


def _extract_ui_micro(
    snap: Optional[Dict[str, Any]],
    section_aliases: Sequence[str],
    field_aliases: Sequence[str],
    stat: str = "median",
) -> Optional[float]:
    data = _bench_data(snap, "ui_micro")
    if not data:
        return None
    node = _find_node_by_aliases(data, section_aliases)
    if not isinstance(node, dict):
        return None
    return _as_stat_value(_find_node_by_aliases(node, field_aliases), stat)


def _extract_profile_frame(
    snap: Optional[Dict[str, Any]],
    scenario_aliases: Sequence[str],
    field_aliases: Sequence[str],
    stat: str = "p95",
) -> Optional[float]:
    data = _bench_data(snap, "ui_frame_timing")
    if not data:
        return None
    scenarios = data.get("scenarios") if isinstance(data.get("scenarios"), dict) else data
    node = _find_node_by_aliases(scenarios, scenario_aliases)
    if not isinstance(node, dict):
        return None
    return _as_stat_value(_find_node_by_aliases(node, field_aliases), stat)


def _extract_io_assets(
    snap: Optional[Dict[str, Any]],
    section_aliases: Sequence[str],
    field_aliases: Sequence[str],
    stat: str = "median",
) -> Optional[float]:
    data = _bench_data(snap, "io_and_assets")
    if not data:
        return None
    node = _find_node_by_aliases(data, section_aliases)
    if not isinstance(node, dict):
        return None
    return _as_stat_value(_find_node_by_aliases(node, field_aliases), stat)


def _lottie_asset_map(snap: Optional[Dict[str, Any]]) -> Dict[str, Dict[str, Any]]:
    data = _bench_data(snap, "io_and_assets")
    if not data:
        return {}
    lottie = _find_node_by_aliases(data, ("lottie_decode", "lottie", "lottie_assets"))
    if not isinstance(lottie, dict):
        return {}
    assets = lottie.get("assets")
    mapping: Dict[str, Dict[str, Any]] = {}
    if isinstance(assets, list):
        for item in assets:
            if not isinstance(item, dict):
                continue
            raw_path = str(item.get("path") or item.get("file") or item.get("name") or "")
            if not raw_path:
                continue
            basename = Path(raw_path).name
            mapping[basename] = item
    elif isinstance(assets, dict):
        for k, v in assets.items():
            if isinstance(v, dict):
                mapping[Path(str(k)).name] = v
    return mapping


def _extract_lottie_decode_ms(
    snap: Optional[Dict[str, Any]], filename: str, stat: str = "median"
) -> Optional[float]:
    assets = _lottie_asset_map(snap)
    entry = assets.get(filename)
    if entry is None:
        target_stem = Path(filename).stem
        for key, candidate in assets.items():
            if Path(key).stem == target_stem:
                entry = candidate
                break
    if not isinstance(entry, dict):
        return None
    val = _find_node_by_aliases(
        entry,
        (
            "lottie_load_ms",
            "total_ms",
            "lottie_parse_ms",
            "decode_ms",
            "parse_ms",
            "duration_ms",
        ),
    )
    return _as_stat_value(val, stat)


def _pair_lottie_entries(
    m0: Dict[str, Dict[str, Any]],
    m1: Dict[str, Dict[str, Any]],
) -> List[Tuple[str, Dict[str, Any], Dict[str, Any]]]:
    """Pair baseline and PR Lottie dicts: reserve all exact-name matches before stem fallback."""
    exact_matched: set[str] = set(m0) & set(m1)
    by_stem_1: Dict[str, List[Tuple[str, Dict[str, Any]]]] = {}
    for k1, v1 in m1.items():
        if k1 not in exact_matched:
            by_stem_1.setdefault(Path(k1).stem, []).append((k1, v1))

    used_1: set[str] = set(exact_matched)
    paired: List[Tuple[str, Dict[str, Any], Dict[str, Any]]] = []
    for k0, v0 in m0.items():
        if k0 in exact_matched:
            paired.append((f"`{k0}`", v0, m1[k0]))
            continue
        stem = Path(k0).stem
        match: Optional[Tuple[str, Dict[str, Any]]] = None
        for k1, v1 in by_stem_1.get(stem, ()):
            if k1 not in used_1:
                match = (k1, v1)
                break
        if match is not None:
            k1, v1 = match
            used_1.add(k1)
            suffix = Path(k1).suffix
            label = f"`{k0}` → `{suffix}`" if suffix else f"`{k0}` → `{k1}`"
            paired.append((label, v0, v1))
        else:
            paired.append((f"`{k0}`", v0, {}))

    for k1, v1 in m1.items():
        if k1 not in used_1:
            paired.append((f"`{k1}`", {}, v1))
    return paired


def format_value(val: Optional[float], unit: str, decimals: int = 1) -> str:
    if val is None:
        return "—"
    if unit == "int":
        return f"{int(round(val)):,}"
    if unit == "ms":
        return f"{val:,.{decimals}f} ms"
    if unit == "MiB":
        return f"{val:,.{decimals}f} MiB"
    if unit == "MB":
        return f"{val:,.{decimals}f} MB"
    if unit == "lines/s":
        return f"{val:,.0f} lines/s"
    if unit == "RPC/min":
        return f"{val:,.1f} /min"
    if unit in ("q/min", "reads/min"):
        return f"{val:,.1f} /min"
    if unit == "%":
        return f"{val:,.{decimals}f}%"
    if unit:
        return f"{val:,.{decimals}f} {unit}"
    return f"{val:,.{decimals}f}"


def compute_delta(
    old: Optional[float], new: Optional[float]
) -> Tuple[Optional[float], Optional[float]]:
    if old is None or new is None:
        return None, None
    diff = new - old
    if old == 0:
        pct = 0.0 if diff == 0 else None
    else:
        pct = (diff / abs(old)) * 100.0
    return diff, pct


def format_delta(
    old: Optional[float],
    new: Optional[float],
    *,
    unit: str = "",
    decimals: int = 1,
    show_abs: bool = False,
) -> str:
    diff, pct = compute_delta(old, new)
    if diff is None:
        return "—"
    sign = "+" if diff > 0 else ""
    if show_abs:
        if unit == "int":
            abs_str = f"{sign}{int(round(diff)):,}"
        elif unit in ("MiB", "MB", "ms"):
            abs_str = f"{sign}{diff:,.{decimals}f} {unit}"
        else:
            abs_str = f"{sign}{diff:,.{decimals}f}"
        if pct is None:
            return abs_str
        return f"{abs_str} ({pct:+.1f}%)"
    if pct is None:
        return f"{sign}{diff:,.{decimals}f}"
    return f"{pct:+.1f}%"


def format_goal_status(
    baseline: Optional[float],
    head: Optional[float],
    *,
    higher_is_better: bool = False,
    goal_pct: float = -50.0,
    unit: str = "",
    decimals: int = 1,
    has_goal: bool = True,
) -> str:
    if not has_goal:
        return "Track (no reg.)"
    if baseline is None:
        return "—"

    if head is None:
        is_integer_unit = unit in ("int", "lines/s") or decimals == 0
        if higher_is_better:
            factor = 1.0 / max(1e-9, 1.0 + (goal_pct / 100.0))
            target = baseline * factor
            if is_integer_unit:
                target = float(math.ceil(target - 1e-12))
            return f"Target >= {format_value(target, unit, decimals)}"
        target = baseline * (1.0 + (goal_pct / 100.0))
        if is_integer_unit:
            target = float(math.floor(target + 1e-12))
        return f"Target <= {format_value(target, unit, decimals)}"

    diff, pct = compute_delta(baseline, head)
    if diff is None:
        return "—"

    if higher_is_better:
        target_pct = ((1.0 / max(1e-9, 1.0 + (goal_pct / 100.0))) - 1.0) * 100.0
        if pct is None:
            return "✅ Improved" if diff > 0 else "⚪ Neutral"
        if pct >= target_pct:
            return f"✅ Met ({pct:+.1f}%)"
        if pct > 2.0:
            return f"🟡 In Progress ({pct:+.1f}%)"
        if pct < -2.0:
            return f"🔴 Regressed ({pct:+.1f}%)"
        return f"⚪ Neutral ({pct:+.1f}%)"

    if baseline == 0:
        if head == 0:
            return "✅ Zero"
        return f"🔴 Regressed (+{format_value(head, unit, decimals)})"
    assert pct is not None
    if pct <= goal_pct:
        return f"✅ Met ({pct:+.1f}%)"
    if pct < -2.0:
        return f"🟡 In Progress ({pct:+.1f}%)"
    if pct > 2.0:
        return f"🔴 Regressed ({pct:+.1f}%)"
    return f"⚪ Neutral ({pct:+.1f}%)"


def _render_md_table(
    headers: Sequence[str],
    rows: Sequence[Sequence[str]],
    alignments: Optional[Sequence[str]] = None,
) -> str:
    aligns = alignments or ["left"] + ["right"] * (len(headers) - 1)
    sep_map = {"left": "---", "right": "---:", "center": ":---:"}
    lines = [
        "| " + " | ".join(headers) + " |",
        "| " + " | ".join(sep_map.get(a, "---") for a in aligns) + " |",
    ]
    for row in rows:
        lines.append("| " + " | ".join(str(cell) for cell in row) + " |")
    return "\n".join(lines)


def _format_env_line(label: str, snap: Dict[str, Any]) -> str:
    env = snap.get("environment") or _dig(snap, "codebase_metrics", "environment") or {}
    git = env.get("git") or {}
    hw = env.get("hardware") or {}
    os_info = env.get("os") or {}
    tc = env.get("toolchain") or {}
    fl = tc.get("flutter") or {}

    short_commit = git.get("short_commit") or "unknown"
    full_commit = git.get("commit")
    branch = git.get("branch") or "unknown"
    dirty = " (dirty)" if git.get("dirty") else ""
    commit_desc = (
        f"`{branch}@{short_commit}` (`{full_commit}`)"
        if full_commit and full_commit != short_commit
        else f"`{branch}@{short_commit}`"
    )
    ts = (
        env.get("timestamp_utc")
        or snap.get("generated_at_utc")
        or snap.get("timestamp_utc")
        or "unknown"
    )
    cpu = hw.get("cpu_model") or "unknown CPU"
    cores = hw.get("cpu_cores")
    ram = hw.get("ram_gib")
    macos_ver = os_info.get("macos_product_version")
    macos_build = os_info.get("macos_build_version")
    machine = os_info.get("machine")
    if macos_ver:
        os_desc = f"macOS {macos_ver}"
        if macos_build:
            os_desc += f" ({macos_build})"
    else:
        os_desc = f"{os_info.get('system', 'OS')} {os_info.get('release', '')}".strip()
    if machine:
        os_desc += f" {machine}"
    fl_ver = fl.get("version") or "unknown"
    dart_ver = fl.get("dart_sdk_version") or "unknown"
    hw_parts = [cpu]
    if cores:
        hw_parts.append(f"{cores} cores")
    if ram:
        hw_parts.append(f"{ram:g} GiB RAM")
    return (
        f"- **{label}**: {commit_desc}{dirty} · {ts} · "
        f"{os_desc} · {', '.join(hw_parts)} · Flutter `{fl_ver}` / Dart `{dart_ver}`"
    )


def _build_performance_delta_rows(
    baseline: Dict[str, Any],
    base: Optional[Dict[str, Any]],
    head: Optional[Dict[str, Any]],
    *,
    goal_pct: float,
) -> List[List[str]]:
    exit_milestone = (
        _dig(_cold_start_section(baseline), "config", "exit_after")
        or _dig(_cold_start_section(head), "config", "exit_after")
        or "access_ready"
    )
    returning_milestone = (
        _dig(
            _cold_start_section(baseline, section_key="cold_start_returning_user"),
            "config",
            "exit_after",
        )
        or _dig(
            _cold_start_section(head, section_key="cold_start_returning_user"),
            "config",
            "exit_after",
        )
        or "lock_ready"
    )

    MetricSpec = Tuple[
        str,
        Callable[[Optional[Dict[str, Any]]], Optional[float]],
        str,
        int,
        bool,
        bool,
    ]
    specs: List[MetricSpec] = [
        (
            f"Cold Start (First-Run): Net `main_start` → `{exit_milestone}` excl. intro wait (median)",
            lambda s: _extract_cold_net(s, exit_milestone, "median"),
            "ms",
            1,
            False,
            True,
        ),
        (
            f"Cold Start (First-Run): Net `main_start` → `{exit_milestone}` excl. intro wait (p95)",
            lambda s: _extract_cold_net(s, exit_milestone, "p95"),
            "ms",
            1,
            False,
            True,
        ),
        (
            f"Cold Start (First-Run): Gross `main_start` → `{exit_milestone}` incl. intro wait (median)",
            lambda s: _extract_cold_milestone(s, exit_milestone, "median"),
            "ms",
            1,
            False,
            False,
        ),
        (
            "Cold Start (First-Run): `main_start` → `first_frame` (median)",
            lambda s: _extract_cold_milestone(s, "first_frame", "median"),
            "ms",
            1,
            False,
            True,
        ),
        (
            "Cold Start (First-Run): `splash_lottie_load` span (median)",
            lambda s: _extract_cold_span(s, "splash_lottie_load", "median"),
            "ms",
            1,
            False,
            True,
        ),
        (
            "Cold Start (First-Run): `splash_init_app` span (median)",
            lambda s: _extract_cold_span(s, "splash_init_app", "median"),
            "ms",
            1,
            False,
            True,
        ),
        (
            "Cold Start (First-Run): Outer Wall-Clock incl. intro wait (median)",
            lambda s: _extract_cold_wall(s, "median"),
            "ms",
            1,
            False,
            False,
        ),
        (
            "Cold Start (First-Run): Peak RSS (median)",
            lambda s: _extract_cold_rss(s, "median"),
            "MiB",
            1,
            False,
            False,
        ),
        (
            "Cold Start (First-Run): Peak Memory Footprint (median)",
            lambda s: _extract_cold_footprint(s, "median"),
            "MiB",
            1,
            False,
            True,
        ),
        (
            f"Cold Start (Returning-User): Net `main_start` → `{returning_milestone}` excl. intro wait (median)",
            lambda s: _extract_cold_net(
                s,
                returning_milestone,
                "median",
                section_key="cold_start_returning_user",
            ),
            "ms",
            1,
            False,
            True,
        ),
        (
            f"Cold Start (Returning-User): Gross `main_start` → `{returning_milestone}` incl. intro wait (median)",
            lambda s: _extract_cold_milestone(
                s,
                returning_milestone,
                "median",
                section_key="cold_start_returning_user",
            ),
            "ms",
            1,
            False,
            False,
        ),
        (
            "Cold Start (Returning-User): Peak Memory Footprint (median)",
            lambda s: _extract_cold_footprint(
                s,
                "median",
                section_key="cold_start_returning_user",
            ),
            "MiB",
            1,
            False,
            False,
        ),
        (
            "RPC S1 (N=5): Immediate Unlock Simulated latency @ 20 ms/RPC (median)",
            lambda s: _extract_rpc_s1(
                s,
                5,
                ("immediate_sim_ms", "immediate_wall_ms", "wall_clock_ms", "wall_ms"),
                "median",
            ),
            "ms",
            1,
            False,
            True,
        ),
        (
            "RPC S1 (N=5): Total RPC Calls (incl. 5s sweep)",
            lambda s: _extract_rpc_s1(
                s,
                5,
                ("post_5s_sweep_total_rpc_count", "total_rpc_calls", "immediate_rpc_count"),
                "median",
            ),
            "int",
            0,
            False,
            True,
        ),
        (
            "RPC S1 (N=5): Duplicate RPC Calls (incl. 5s sweep)",
            lambda s: _extract_rpc_s1(
                s,
                5,
                ("post_5s_sweep_duplicate_rpc_count", "duplicate_rpc_calls", "immediate_duplicate_rpc_count"),
                "median",
            ),
            "int",
            0,
            False,
            True,
        ),
        (
            "RPC S1 (N=10): Total RPC Calls (incl. 5s sweep)",
            lambda s: _extract_rpc_s1(
                s,
                10,
                ("post_5s_sweep_total_rpc_count", "total_rpc_calls", "immediate_rpc_count"),
                "median",
            ),
            "int",
            0,
            False,
            True,
        ),
        (
            "RPC S2: Address Switch & Tab Round-Trip Total RPCs",
            lambda s: _extract_rpc_scenario(
                s,
                ("s2_address_switch_and_tab_roundtrip", "s2", "s2_tab_round_trip"),
                ("total_rpc_count", "total_rpc_calls"),
                "median",
            ),
            "int",
            0,
            False,
            True,
        ),
        (
            "RPC S2: Address Switch & Tab Round-Trip Duplicate RPCs",
            lambda s: _extract_rpc_scenario(
                s,
                ("s2_address_switch_and_tab_roundtrip", "s2", "s2_tab_round_trip"),
                ("total_duplicate_rpc_count", "duplicate_rpc_calls"),
                "median",
            ),
            "int",
            0,
            False,
            True,
        ),
        (
            "RPC S2: Address Switch & Tab Round-Trip Simulated latency @ 20 ms/RPC (median)",
            lambda s: _extract_rpc_scenario(
                s,
                ("s2_address_switch_and_tab_roundtrip", "s2", "s2_tab_round_trip"),
                ("total_sim_ms", "total_wall_ms", "wall_clock_ms", "wall_ms"),
                "median",
            ),
            "ms",
            1,
            False,
            False,
        ),
        (
            "RPC S3: Idle Unlocked Background RPC Rate",
            lambda s: _extract_rpc_scenario(
                s,
                ("s3_background_idle_poll_budget", "s3", "s3_idle_poll"),
                ("unlocked_rpcs_per_min", "idle_unlocked_rpcs_per_min"),
                "median",
            ),
            "RPC/min",
            1,
            False,
            True,
        ),
        (
            "RPC S3: Locked Background RPC Rate",
            lambda s: _extract_rpc_scenario(
                s,
                ("s3_background_idle_poll_budget", "s3", "s3_idle_poll"),
                ("locked_rpcs_per_min", "idle_locked_rpcs_per_min"),
                "median",
            ),
            "RPC/min",
            1,
            False,
            True,
        ),
        (
            "RPC S3: Idle HTLC Sync Repo Reads/min (Unlocked, 0 swaps)",
            lambda s: _extract_rpc_scenario(
                s,
                ("s3_background_idle_poll_budget", "s3", "s3_idle_poll"),
                (
                    "htlc_sync_repo_reads_per_min_unlocked",
                    "htlc_sqlcipher_queries_per_min_unlocked",
                    "htlc_sqlcipher_queries_per_min",
                    "sqlcipher_queries_per_min",
                ),
                "median",
            ),
            "reads/min",
            1,
            False,
            True,
        ),
        (
            "UI Micro: Pointer-Burst (500 moves) CPU (median)",
            lambda s: _extract_ui_micro(
                s,
                ("pointer_burst", "pointer_hover_burst"),
                ("burst_cpu_ms", "cpu_ms"),
                "median",
            ),
            "ms",
            2,
            False,
            True,
        ),
        (
            "UI Micro: Pointer-Burst `LockBloc` Events",
            lambda s: _extract_ui_micro(
                s,
                ("pointer_burst", "pointer_hover_burst"),
                ("lock_bloc_events",),
                "median",
            ),
            "int",
            0,
            False,
            True,
        ),
        (
            "UI Micro: Pointer-Burst Timer Recreations",
            lambda s: _extract_ui_micro(
                s,
                ("pointer_burst", "pointer_hover_burst"),
                ("auto_lock_timer_recreations",),
                "median",
            ),
            "int",
            0,
            False,
            True,
        ),
        (
            "UI Micro: Dashboard 200-Row Scroll CPU (median)",
            lambda s: _extract_ui_micro(
                s,
                ("dashboard_scroll_200", "dashboard_scroll"),
                ("cpu_ms",),
                "median",
            ),
            "ms",
            2,
            False,
            True,
        ),
        (
            "UI Profile (`--profile`): Idle Dashboard Frames (2s, test binding)",
            lambda s: _extract_profile_frame(
                s,
                ("dashboard_idle_2s", "dashboard_idle_120", "idle_dashboard", "dashboard_idle"),
                ("frame_count",),
                "median",
            ),
            "int",
            0,
            False,
            False,
        ),
        (
            "UI Profile (`--profile`): Idle Dashboard Frame Build p95",
            lambda s: _extract_profile_frame(
                s,
                ("dashboard_idle_2s", "dashboard_idle_120", "idle_dashboard", "dashboard_idle"),
                ("build_ms", "build_p95_ms"),
                "p95",
            ),
            "ms",
            2,
            False,
            False,
        ),
        (
            "UI Profile (`--profile`): Pointer-Burst Frame Build p95",
            lambda s: _extract_profile_frame(
                s,
                ("pointer_burst_500", "pointer_burst"),
                ("build_ms", "build_p95_ms"),
                "p95",
            ),
            "ms",
            2,
            False,
            False,
        ),
        (
            "UI Profile (`--profile`): Dashboard Scroll Frame Build p95",
            lambda s: _extract_profile_frame(
                s,
                ("dashboard_scroll_200", "dashboard_scroll"),
                ("build_ms", "build_p95_ms"),
                "p95",
            ),
            "ms",
            2,
            False,
            False,
        ),
        (
            "I/O Logger: 1,000 Redacted Log Lines (median)",
            lambda s: _extract_io_assets(
                s,
                ("logger_1000_lines", "logger", "logger_benchmark"),
                ("elapsed_ms", "duration_ms", "total_ms"),
                "median",
            ),
            "ms",
            1,
            False,
            True,
        ),
        (
            "I/O Logger: Throughput (lines/sec)",
            lambda s: _extract_io_assets(
                s,
                ("logger_1000_lines", "logger", "logger_benchmark"),
                ("lines_per_sec", "throughput_lines_per_sec"),
                "median",
            ),
            "lines/s",
            0,
            True,
            True,
        ),
        (
            "Assets Lottie: `ic_anim_splash.json` Full `AssetLottie.load` (median)",
            lambda s: _extract_lottie_decode_ms(s, "ic_anim_splash.json", "median"),
            "ms",
            1,
            False,
            True,
        ),
        (
            "Assets Lottie: `ic_anim_welcome.json` Full `AssetLottie.load` (median)",
            lambda s: _extract_lottie_decode_ms(s, "ic_anim_welcome.json", "median"),
            "ms",
            1,
            False,
            True,
        ),
    ]

    effective_base = (
        base if base is not None else (baseline if head is not None else None)
    )
    rows: List[List[str]] = []
    for label, extractor, unit, dec, higher_is_better, has_goal in specs:
        v_base0 = extractor(baseline)
        v_pr_base = extractor(effective_base) if effective_base is not None else None
        v_head = extractor(head) if head is not None else None
        if v_base0 is None and v_pr_base is None and v_head is None:
            continue
        rows.append(
            [
                label,
                format_value(v_base0, unit, dec),
                format_value(v_pr_base, unit, dec),
                format_value(v_head, unit, dec),
                format_delta(v_pr_base, v_head),
                format_delta(v_base0, v_head),
                format_goal_status(
                    v_base0,
                    v_head,
                    higher_is_better=higher_is_better,
                    goal_pct=goal_pct,
                    unit=unit,
                    decimals=dec,
                    has_goal=has_goal,
                ),
            ]
        )
    return rows


def _build_codebase_trimming_rows(
    baseline: Dict[str, Any],
    base: Optional[Dict[str, Any]],
    head: Optional[Dict[str, Any]],
) -> List[List[str]]:
    effective_base = (
        base if base is not None else (baseline if head is not None else None)
    )

    TrimSpec = Tuple[
        str,
        Callable[[Optional[Dict[str, Any]]], Optional[float]],
        str,
        int,
    ]
    specs: List[TrimSpec] = [
        (
            "Hand-written Dart LOC (`lib/`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dart", "scopes", "lib", "hand_written", "loc")
            ),
            "int",
            0,
        ),
        (
            "Hand-written Dart files (`lib/`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dart", "scopes", "lib", "hand_written", "files")
            ),
            "int",
            0,
        ),
        (
            "Hand-written Dart LOC (`test/`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dart", "scopes", "test", "hand_written", "loc")
            ),
            "int",
            0,
        ),
        (
            "Hand-written Dart LOC (`integration_test/`)",
            lambda s: _first_number(
                _dig(
                    _codebase_section(s),
                    "dart",
                    "scopes",
                    "integration_test",
                    "hand_written",
                    "loc",
                )
            ),
            "int",
            0,
        ),
        (
            "Hand-written Dart LOC (`tool/`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dart", "scopes", "tool", "hand_written", "loc")
            ),
            "int",
            0,
        ),
        (
            "Hand-written Dart LOC (`tool/`, excl. `tool/benchmark/`)",
            lambda s: _first_number(
                _dig(
                    _codebase_section(s),
                    "dart",
                    "scopes_excluding_benchmarks",
                    "tool",
                    "loc",
                )
            ),
            "int",
            0,
        ),
        (
            "Generated Dart LOC (`lib/`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dart", "scopes", "lib", "generated", "loc")
            ),
            "int",
            0,
        ),
        (
            "Generated Dart files (`lib/`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dart", "scopes", "lib", "generated", "files")
            ),
            "int",
            0,
        ),
        (
            "Feature folders (`lib/rearchitecture/features/`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dart", "rearchitecture_features", "folder_count")
            ),
            "int",
            0,
        ),
        (
            "Direct `dependencies` (`pubspec.yaml`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dependencies", "pubspec", "direct_dependencies_count")
            ),
            "int",
            0,
        ),
        (
            "Direct `dev_dependencies` (`pubspec.yaml`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dependencies", "pubspec", "dev_dependencies_count")
            ),
            "int",
            0,
        ),
        (
            "Total packages (`pubspec.lock`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dependencies", "lockfile", "total_packages_count")
            ),
            "int",
            0,
        ),
        (
            "Transitive packages (`pubspec.lock`)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "dependencies", "lockfile", "transitive_count")
            ),
            "int",
            0,
        ),
        (
            "`assets/` total size (MiB)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "assets", "total_mib"),
                _dig(_codebase_section(s), "assets", "total_mb"),
            ),
            "MiB",
            2,
        ),
        (
            "`assets/` file count",
            lambda s: _first_number(_dig(_codebase_section(s), "assets", "total_files")),
            "int",
            0,
        ),
        (
            "`assets/lottie/` total size (MiB)",
            lambda s: _first_number(
                _dig(_codebase_section(s), "assets", "by_subdir", "assets/lottie", "mib"),
                _dig(_codebase_section(s), "assets", "by_subdir", "assets/lottie", "mb"),
            ),
            "MiB",
            2,
        ),
        (
            "macOS `.app` total bundle size (MiB)",
            lambda s: _extract_bundle_metric(s, "total_mib"),
            "MiB",
            2,
        ),
        (
            "macOS `flutter_assets` size (MiB)",
            lambda s: _extract_bundle_metric(s, "flutter_assets_mib"),
            "MiB",
            2,
        ),
        (
            "macOS `flutter_vector_icons` fonts (MiB)",
            lambda s: _extract_bundle_metric(s, "flutter_vector_icons_mib"),
            "MiB",
            2,
        ),
    ]

    rows: List[List[str]] = []
    for label, extractor, unit, dec in specs:
        v0 = extractor(baseline)
        vb = extractor(effective_base) if effective_base is not None else None
        vh = extractor(head) if head is not None else None
        if v0 is None and vb is None and vh is None:
            continue
        rows.append(
            [
                label,
                format_value(v0, unit, dec),
                format_value(vb, unit, dec),
                format_value(vh, unit, dec),
                format_delta(vb, vh, unit=unit, decimals=dec, show_abs=True),
                format_delta(v0, vh, unit=unit, decimals=dec, show_abs=True),
            ]
        )
    return rows


def _ordered_union_keys(*dicts: Dict[str, Any]) -> List[str]:
    keys: List[str] = []
    for d in dicts:
        for k in d:
            if k not in keys:
                keys.append(k)
    return keys


def _render_single_cold_start_breakdown(
    baseline: Dict[str, Any],
    head: Optional[Dict[str, Any]],
    *,
    section_key: str,
    heading: str,
) -> Optional[str]:
    cs0 = _cold_start_section(baseline, section_key=section_key)
    cs1 = _cold_start_section(head, section_key=section_key)
    s0 = cs0.get("summary") if isinstance(cs0.get("summary"), dict) else {}
    s1 = cs1.get("summary") if isinstance(cs1.get("summary"), dict) else {}
    if not s0 and not s1:
        return None

    sections: List[str] = [heading]

    cfg0 = cs0.get("config") if isinstance(cs0.get("config"), dict) else {}
    if cfg0 and head is None:
        mode = cfg0.get("mode", "release")
        runs = cfg0.get("runs")
        warmup = cfg0.get("warmup")
        exit_after = cfg0.get("exit_after", "access_ready")
        ok_runs = s0.get("successful_runs")
        seed_note = (
            ", synthetic dummy keystore seeded per run"
            if cfg0.get("seed_returning_user")
            else ""
        )
        sections.append(
            f"\n_Config: macOS `--{mode}`, `exit_after={exit_after}`{seed_note}, "
            f"{ok_runs}/{runs} measured runs succeeded (+{warmup} discarded warmup)._"
        )

    proc_rows: List[List[str]] = []
    for label, keys, unit, dec in (
        ("Outer wall-clock incl. intro wait (`ms`)", ("wall_clock_ms",), "ms", 1),
        ("Net cold start excl. intro wait (`ms`)", ("net_cold_start_ms",), "ms", 1),
        ("Peak RSS (`MiB`)", ("peak_rss_mib", "peak_rss_mb"), "MiB", 1),
        (
            "Peak memory footprint (`MiB`)",
            ("peak_memory_footprint_mib", "peak_memory_footprint_mb"),
            "MiB",
            1,
        ),
    ):
        raw0 = _first_present(s0, *keys)
        raw1 = _first_present(s1, *keys)
        st0 = raw0 if isinstance(raw0, dict) else {}
        st1 = raw1 if isinstance(raw1, dict) else {}
        med0, p95_0 = _as_stat_value(st0, "median"), _as_stat_value(st0, "p95")
        med1, p95_1 = _as_stat_value(st1, "median"), _as_stat_value(st1, "p95")
        if med0 is None and med1 is None:
            continue
        if head is not None:
            proc_rows.append(
                [
                    label,
                    format_value(med0, unit, dec),
                    format_value(p95_0, unit, dec),
                    format_value(med1, unit, dec),
                    format_value(p95_1, unit, dec),
                    format_delta(med0, med1),
                ]
            )
        else:
            proc_rows.append(
                [
                    label,
                    format_value(med0, unit, dec),
                    format_value(p95_0, unit, dec),
                    format_value(_as_stat_value(st0, "min"), unit, dec),
                    format_value(_as_stat_value(st0, "max"), unit, dec),
                    format_value(_as_stat_value(st0, "mean"), unit, dec),
                ]
            )
    if proc_rows:
        sections.append("\n#### Process Wall-Clock & Memory\n")
        if head is not None:
            sections.append(
                _render_md_table(
                    ["Metric", "Baseline Med", "Baseline p95", "This PR Med", "This PR p95", "Delta (Med)"],
                    proc_rows,
                )
            )
        else:
            sections.append(
                _render_md_table(["Metric", "Median", "p95", "Min", "Max", "Mean"], proc_rows)
            )

    for title, bucket_key in (
        ("Milestones (`t_ms` from `main_start`)", "milestones_ms"),
        ("Spans (`dur_ms`)", "spans_ms"),
        ("Derived Intervals (`ms`)", "derived_ms"),
    ):
        b0 = s0.get(bucket_key) if isinstance(s0.get(bucket_key), dict) else {}
        b1 = s1.get(bucket_key) if isinstance(s1.get(bucket_key), dict) else {}
        keys = _ordered_union_keys(b0, b1)
        if not keys:
            continue
        rows: List[List[str]] = []
        for k in keys:
            st0 = b0.get(k) if isinstance(b0.get(k), dict) else {}
            st1 = b1.get(k) if isinstance(b1.get(k), dict) else {}
            med0, p95_0 = _as_stat_value(st0, "median"), _as_stat_value(st0, "p95")
            med1, p95_1 = _as_stat_value(st1, "median"), _as_stat_value(st1, "p95")
            if head is not None:
                rows.append(
                    [
                        f"`{k}`",
                        format_value(med0, "ms", 1),
                        format_value(p95_0, "ms", 1),
                        format_value(med1, "ms", 1),
                        format_value(p95_1, "ms", 1),
                        format_delta(med0, med1),
                    ]
                )
            else:
                rows.append(
                    [
                        f"`{k}`",
                        format_value(med0, "ms", 1),
                        format_value(p95_0, "ms", 1),
                        format_value(_as_stat_value(st0, "min"), "ms", 1),
                        format_value(_as_stat_value(st0, "max"), "ms", 1),
                        format_value(_as_stat_value(st0, "mean"), "ms", 1),
                    ]
                )
        sections.append(f"\n#### {title}\n")
        if head is not None:
            sections.append(
                _render_md_table(
                    ["Name", "Baseline Med", "Baseline p95", "This PR Med", "This PR p95", "Delta (Med)"],
                    rows,
                )
            )
        else:
            sections.append(
                _render_md_table(["Name", "Median", "p95", "Min", "Max", "Mean"], rows)
            )

    return "\n".join(sections)


def _render_cold_start_breakdown(
    baseline: Dict[str, Any],
    head: Optional[Dict[str, Any]],
) -> Optional[str]:
    blocks: List[str] = []
    first_run = _render_single_cold_start_breakdown(
        baseline,
        head,
        section_key="cold_start",
        heading="### Cold-Start Spans & Milestones Breakdown (First-Run)",
    )
    if first_run:
        blocks.append(first_run)
    returning = _render_single_cold_start_breakdown(
        baseline,
        head,
        section_key="cold_start_returning_user",
        heading="### Cold-Start Spans & Milestones Breakdown (Returning-User `lock_ready`)",
    )
    if returning:
        blocks.append(returning)
    return "\n\n".join(blocks) if blocks else None


def _render_rpc_breakdown(
    baseline: Dict[str, Any],
    head: Optional[Dict[str, Any]],
) -> Optional[str]:
    d0 = _bench_data(baseline, "rpc")
    d1 = _bench_data(head, "rpc")
    if not d0 and not d1:
        return None

    sections: List[str] = ["### RPC Scenarios Breakdown (S1 / S2 / S3)"]

    # S1: Post-Unlock -> Dashboard Populated (n1, n5, n10)
    s1_0 = _find_node_by_aliases(d0, ("s1_post_unlock", "s1")) or {}
    s1_1 = _find_node_by_aliases(d1, ("s1_post_unlock", "s1")) or {}
    if isinstance(s1_0, dict) or isinstance(s1_1, dict):
        s1_keys = _ordered_union_keys(
            s1_0 if isinstance(s1_0, dict) else {},
            s1_1 if isinstance(s1_1, dict) else {},
        )
        s1_rows: List[List[str]] = []
        for nk in s1_keys:
            r0 = s1_0.get(nk) if isinstance(s1_0, dict) and isinstance(s1_0.get(nk), dict) else {}
            r1 = s1_1.get(nk) if isinstance(s1_1, dict) and isinstance(s1_1.get(nk), dict) else {}
            if not r0 and not r1:
                continue
            w0 = _as_stat_value(
                _first_present(r0, "immediate_sim_ms", "immediate_wall_ms", "wall_clock_ms"),
                "median",
            )
            wp0 = _as_stat_value(
                _first_present(r0, "immediate_sim_ms", "immediate_wall_ms", "wall_clock_ms"),
                "p95",
            )
            imm0 = _as_stat_value(r0.get("immediate_rpc_count"), "median")
            tot0 = _as_stat_value(
                _first_present(r0, "post_5s_sweep_total_rpc_count", "total_rpc_calls"),
                "median",
            )
            dup0 = _as_stat_value(
                _first_present(r0, "post_5s_sweep_duplicate_rpc_count", "duplicate_rpc_calls"),
                "median",
            )
            if head is not None:
                w1 = _as_stat_value(
                    _first_present(r1, "immediate_sim_ms", "immediate_wall_ms", "wall_clock_ms"),
                    "median",
                )
                tot1 = _as_stat_value(
                    _first_present(r1, "post_5s_sweep_total_rpc_count", "total_rpc_calls"),
                    "median",
                )
                dup1 = _as_stat_value(
                    _first_present(r1, "post_5s_sweep_duplicate_rpc_count", "duplicate_rpc_calls"),
                    "median",
                )
                s1_rows.append(
                    [
                        f"`{nk}`",
                        format_value(w0, "ms", 1),
                        format_value(w1, "ms", 1),
                        format_delta(w0, w1),
                        format_value(tot0, "int", 0),
                        format_value(tot1, "int", 0),
                        format_delta(tot0, tot1),
                        format_value(dup0, "int", 0),
                        format_value(dup1, "int", 0),
                    ]
                )
            else:
                s1_rows.append(
                    [
                        f"`{nk}`",
                        format_value(w0, "ms", 1),
                        format_value(wp0, "ms", 1),
                        format_value(imm0, "int", 0),
                        format_value(tot0, "int", 0),
                        format_value(dup0, "int", 0),
                    ]
                )
        if s1_rows:
            sections.append("\n#### S1 — Post-Unlock → Dashboard Populated (Simulated @ 20 ms/RPC)\n")
            if head is not None:
                sections.append(
                    _render_md_table(
                        ["Addresses", "Base Sim Lat", "PR Sim Lat", "Sim Delta", "Base RPCs", "PR RPCs", "RPC Delta", "Base Dups", "PR Dups"],
                        s1_rows,
                    )
                )
            else:
                sections.append(
                    _render_md_table(
                        ["Addresses", "Sim Lat Med", "Sim Lat p95", "Immediate RPCs", "Total RPCs (+5s)", "Duplicate RPCs (+5s)"],
                        s1_rows,
                    )
                )

    # S2 & S3 summary table
    s2_0 = _find_node_by_aliases(d0, ("s2_address_switch_and_tab_roundtrip", "s2")) or {}
    s2_1 = _find_node_by_aliases(d1, ("s2_address_switch_and_tab_roundtrip", "s2")) or {}
    s3_0 = _find_node_by_aliases(d0, ("s3_background_idle_poll_budget", "s3")) or {}
    s3_1 = _find_node_by_aliases(d1, ("s3_background_idle_poll_budget", "s3")) or {}

    s23_specs = [
        ("S2: Address Switch RPCs", s2_0, s2_1, ("address_switch_rpc_count",), "int", 0),
        ("S2: Tab Round-Trip RPCs", s2_0, s2_1, ("tab_roundtrip_rpc_count",), "int", 0),
        ("S2: Total RPCs", s2_0, s2_1, ("total_rpc_count",), "int", 0),
        ("S2: Duplicate RPCs", s2_0, s2_1, ("total_duplicate_rpc_count",), "int", 0),
        (
            "S2: Total Simulated latency @ 20 ms/RPC (median)",
            s2_0,
            s2_1,
            ("total_sim_ms", "total_wall_ms"),
            "ms",
            1,
        ),
        ("S3: Unlocked Idle RPCs/min", s3_0, s3_1, ("unlocked_rpcs_per_min",), "RPC/min", 1),
        ("S3: Locked Idle RPCs/min", s3_0, s3_1, ("locked_rpcs_per_min",), "RPC/min", 1),
        (
            "S3: HTLC Sync Repo Reads/min (Unlocked)",
            s3_0,
            s3_1,
            (
                "htlc_sync_repo_reads_per_min_unlocked",
                "htlc_sqlcipher_queries_per_min_unlocked",
            ),
            "reads/min",
            1,
        ),
        (
            "S3: HTLC Sync Repo Reads/min (Locked)",
            s3_0,
            s3_1,
            (
                "htlc_sync_repo_reads_per_min_locked",
                "htlc_sqlcipher_queries_per_min_locked",
            ),
            "reads/min",
            1,
        ),
    ]
    s23_rows: List[List[str]] = []
    for label, src0, src1, keys, unit, dec in s23_specs:
        raw0 = _first_present(src0, *keys) if isinstance(src0, dict) else None
        raw1 = _first_present(src1, *keys) if isinstance(src1, dict) else None
        v0 = _as_stat_value(raw0, "median")
        v1 = _as_stat_value(raw1, "median")
        if v0 is None and v1 is None:
            continue
        if head is not None:
            s23_rows.append(
                [label, format_value(v0, unit, dec), format_value(v1, unit, dec), format_delta(v0, v1)]
            )
        else:
            p95_0 = _as_stat_value(raw0, "p95")
            s23_rows.append(
                [label, format_value(v0, unit, dec), format_value(p95_0, unit, dec)]
            )
    if s23_rows:
        sections.append("\n#### S2 (Address Switch & Tab Round-Trip) & S3 (Background Idle Poll Budget)\n")
        if head is not None:
            sections.append(_render_md_table(["Metric", "Baseline", "This PR", "Delta"], s23_rows))
        else:
            sections.append(_render_md_table(["Metric", "Value / Median", "p95"], s23_rows))

    s2_steps0 = s2_0.get("per_step_rpc_sample") if isinstance(s2_0, dict) else None
    s2_steps1 = s2_1.get("per_step_rpc_sample") if isinstance(s2_1, dict) else None
    s2_sim0 = s2_0.get("per_step_sim_ms_sample") if isinstance(s2_0, dict) else None
    if isinstance(s2_steps0, dict) or isinstance(s2_steps1, dict):
        step_keys = _ordered_union_keys(
            s2_steps0 if isinstance(s2_steps0, dict) else {},
            s2_steps1 if isinstance(s2_steps1, dict) else {},
        )
        step_rows: List[List[str]] = []
        for sk in step_keys:
            sv0 = _first_number(s2_steps0.get(sk) if isinstance(s2_steps0, dict) else None)
            sv1 = _first_number(s2_steps1.get(sk) if isinstance(s2_steps1, dict) else None)
            if head is not None:
                step_rows.append(
                    [f"`{sk}`", format_value(sv0, "int", 0), format_value(sv1, "int", 0), format_delta(sv0, sv1)]
                )
            else:
                if isinstance(s2_sim0, dict) and sk in s2_sim0:
                    step_rows.append(
                        [
                            f"`{sk}`",
                            format_value(sv0, "int", 0),
                            format_value(_first_number(s2_sim0.get(sk)), "ms", 1),
                        ]
                    )
                else:
                    step_rows.append([f"`{sk}`", format_value(sv0, "int", 0)])
        if step_rows:
            sections.append("\n#### S2 Per-Step RPC Sample\n")
            if head is not None:
                sections.append(_render_md_table(["Step", "Baseline RPCs", "This PR RPCs", "Delta"], step_rows))
            elif step_rows and len(step_rows[0]) == 3:
                sections.append(
                    _render_md_table(
                        ["Step", "RPCs", "Simulated Latency @ 20 ms/RPC"],
                        step_rows,
                    )
                )
            else:
                sections.append(_render_md_table(["Step", "RPCs"], step_rows))

    return "\n".join(sections) if len(sections) > 1 else None


def _render_profile_frame_breakdown(
    baseline: Dict[str, Any],
    head: Optional[Dict[str, Any]],
) -> Optional[str]:
    d0 = _bench_data(baseline, "ui_frame_timing")
    d1 = _bench_data(head, "ui_frame_timing")
    if not d0 and not d1:
        return None
    sc0 = d0.get("scenarios") if isinstance(d0.get("scenarios"), dict) else d0
    sc1 = d1.get("scenarios") if isinstance(d1.get("scenarios"), dict) else d1
    keys = _ordered_union_keys(
        sc0 if isinstance(sc0, dict) else {},
        sc1 if isinstance(sc1, dict) else {},
    )

    rows: List[List[str]] = []
    for k in keys:
        v0 = sc0.get(k) if isinstance(sc0, dict) and isinstance(sc0.get(k), dict) else {}
        v1 = sc1.get(k) if isinstance(sc1, dict) and isinstance(sc1.get(k), dict) else {}
        if not v0 and not v1:
            continue
        if "build_ms" not in v0 and "build_ms" not in v1 and "raster_ms" not in v0 and "raster_ms" not in v1:
            continue
        if head is not None:
            b0 = _as_stat_value(v0.get("build_ms"), "p95")
            b1 = _as_stat_value(v1.get("build_ms"), "p95")
            r0 = _as_stat_value(v0.get("raster_ms"), "p95")
            r1 = _as_stat_value(v1.get("raster_ms"), "p95")
            dr0 = _first_number(v0.get("dropped_frames"))
            dr1 = _first_number(v1.get("dropped_frames"))
            rows.append(
                [
                    f"`{k}`",
                    format_value(b0, "ms", 2),
                    format_value(b1, "ms", 2),
                    format_delta(b0, b1),
                    format_value(r0, "ms", 2),
                    format_value(r1, "ms", 2),
                    format_delta(r0, r1),
                    format_value(dr0, "int", 0),
                    format_value(dr1, "int", 0),
                ]
            )
        else:
            dropped = _first_number(v0.get("dropped_frames"))
            dropped_pct = _first_number(v0.get("dropped_frame_pct"))
            dropped_str = (
                f"{int(round(dropped)):,} ({dropped_pct:.2f}%)"
                if dropped is not None and dropped_pct is not None
                else format_value(dropped, "int", 0)
            )
            rows.append(
                [
                    f"`{k}`",
                    format_value(_first_number(v0.get("frame_count")), "int", 0),
                    format_value(_as_stat_value(v0.get("build_ms"), "median"), "ms", 2),
                    format_value(_as_stat_value(v0.get("build_ms"), "p95"), "ms", 2),
                    format_value(_as_stat_value(v0.get("build_ms"), "max"), "ms", 2),
                    format_value(_as_stat_value(v0.get("raster_ms"), "median"), "ms", 2),
                    format_value(_as_stat_value(v0.get("raster_ms"), "p95"), "ms", 2),
                    format_value(_as_stat_value(v0.get("total_ms"), "p95"), "ms", 2),
                    format_value(_as_stat_value(v0.get("total_ms"), "max"), "ms", 2),
                    dropped_str,
                ]
            )
    if not rows:
        return None
    if head is not None:
        table = _render_md_table(
            ["Scenario", "Base Build p95", "PR Build p95", "Build Delta", "Base Raster p95", "PR Raster p95", "Raster Delta", "Base Dropped", "PR Dropped"],
            rows,
        )
    else:
        table = _render_md_table(
            ["Scenario", "Frames", "Build p50", "Build p95", "Build Max", "Raster p50", "Raster p95", "Total p95", "Total Max", "Dropped (>16.67ms, 60 Hz)"],
            rows,
        )
    note = (
        "_Dropped frames use the 60 Hz reference frame budget (`16.67 ms`). "
        "`dashboard_idle_2s` observes a 2s real-time window under "
        "`IntegrationTestWidgetsFlutterBinding` (`fullyLive`) without manual "
        "`tester.pump()` calls; tracked only because production ambient "
        "animations are gated off under test bindings and `fullyLive` latches "
        "vsync frames after any scheduled frame._"
    )
    return f"### Profile UI Frame Timings (`--profile` macOS)\n\n{note}\n\n{table}"


def _render_ui_micro_breakdown(
    baseline: Dict[str, Any],
    head: Optional[Dict[str, Any]],
) -> Optional[str]:
    d0 = _bench_data(baseline, "ui_micro")
    d1 = _bench_data(head, "ui_micro")
    if not d0 and not d1:
        return None

    sections: List[str] = ["### UI Micro-Benchmarks Breakdown"]

    pb0 = d0.get("pointer_burst") if isinstance(d0.get("pointer_burst"), dict) else {}
    pb1 = d1.get("pointer_burst") if isinstance(d1.get("pointer_burst"), dict) else {}
    pb_rows: List[List[str]] = []
    for label, key, unit, dec in (
        ("`LockBloc` events", "lock_bloc_events", "int", 0),
        ("`LockBloc` emissions", "lock_bloc_emissions", "int", 0),
        ("Auto-lock timer recreations", "auto_lock_timer_recreations", "int", 0),
        ("Burst CPU (median)", "burst_cpu_ms", "ms", 2),
    ):
        v0 = _as_stat_value(pb0.get(key), "median")
        v1 = _as_stat_value(pb1.get(key), "median")
        if v0 is None and v1 is None:
            continue
        if head is not None:
            pb_rows.append([label, format_value(v0, unit, dec), format_value(v1, unit, dec), format_delta(v0, v1)])
        else:
            p95_0 = _as_stat_value(pb0.get(key), "p95")
            pb_rows.append([label, format_value(v0, unit, dec), format_value(p95_0, unit, dec)])
    if pb_rows:
        sections.append("\n#### Pointer-Burst (500 hover/move + 20 scroll + 20 key events)\n")
        if head is not None:
            sections.append(_render_md_table(["Metric", "Baseline", "This PR", "Delta"], pb_rows))
        else:
            sections.append(_render_md_table(["Metric", "Value / Median", "p95"], pb_rows))

    wr0 = d0.get("widget_rebuilds") if isinstance(d0.get("widget_rebuilds"), dict) else {}
    wr1 = d1.get("widget_rebuilds") if isinstance(d1.get("widget_rebuilds"), dict) else {}
    wr_keys = _ordered_union_keys(wr0, wr1)
    wr_rows: List[List[str]] = []
    for k in wr_keys:
        r0 = wr0.get(k) if isinstance(wr0.get(k), dict) else {}
        r1 = wr1.get(k) if isinstance(wr1.get(k), dict) else {}
        c0 = _as_stat_value(r0.get("cpu_ms"), "median")
        c1 = _as_stat_value(r1.get("cpu_ms"), "median")
        rb0 = _as_stat_value(r0.get("widget_rebuilds"), "median")
        rb1 = _as_stat_value(r1.get("widget_rebuilds"), "median")
        if head is not None:
            wr_rows.append(
                [
                    f"`{k}`",
                    format_value(c0, "ms", 2),
                    format_value(c1, "ms", 2),
                    format_delta(c0, c1),
                    format_value(rb0, "int", 0),
                    format_value(rb1, "int", 0),
                    format_delta(rb0, rb1),
                ]
            )
        else:
            wr_rows.append(
                [
                    f"`{k}`",
                    format_value(c0, "ms", 2),
                    format_value(_as_stat_value(r0.get("cpu_ms"), "p95"), "ms", 2),
                    format_value(rb0, "int", 0),
                ]
            )
    if wr_rows:
        sections.append("\n#### Widget Rebuilds & List Build\n")
        if head is not None:
            sections.append(
                _render_md_table(
                    ["Scenario", "Base CPU Med", "PR CPU Med", "CPU Delta", "Base Rebuilds", "PR Rebuilds", "Rebuild Delta"],
                    wr_rows,
                )
            )
        else:
            sections.append(
                _render_md_table(["Scenario", "CPU Med", "CPU p95", "Widget Rebuilds"], wr_rows)
            )

    return "\n".join(sections) if len(sections) > 1 else None


def _render_io_assets_breakdown(
    baseline: Dict[str, Any],
    head: Optional[Dict[str, Any]],
) -> Optional[str]:
    d0 = _bench_data(baseline, "io_and_assets")
    d1 = _bench_data(head, "io_and_assets")
    if not d0 and not d1:
        return None

    sections: List[str] = ["### Logger & Lottie Decode Micro-Benchmarks"]

    lg0 = _find_node_by_aliases(d0, ("logger_1000_lines", "logger")) or {}
    lg1 = _find_node_by_aliases(d1, ("logger_1000_lines", "logger")) or {}
    if isinstance(lg0, dict) or isinstance(lg1, dict):
        lg_rows: List[List[str]] = []
        for label, key, unit, dec in (
            ("1,000 log lines elapsed (median)", "elapsed_ms", "ms", 1),
            ("1,000 log lines elapsed (p95)", "elapsed_ms", "ms", 1),
            ("Throughput (lines/sec)", "lines_per_sec", "lines/s", 0),
            ("Total bytes written", "total_bytes_written", "int", 0),
        ):
            stat = "p95" if "(p95)" in label else "median"
            v0 = _as_stat_value(lg0.get(key) if isinstance(lg0, dict) else None, stat)
            v1 = _as_stat_value(lg1.get(key) if isinstance(lg1, dict) else None, stat)
            if v0 is None and v1 is None:
                continue
            if head is not None:
                lg_rows.append([label, format_value(v0, unit, dec), format_value(v1, unit, dec), format_delta(v0, v1)])
            else:
                lg_rows.append([label, format_value(v0, unit, dec)])
        if lg_rows:
            sections.append("\n#### Logger Micro-Benchmark (1,000 Redacted Log Lines)\n")
            if head is not None:
                sections.append(_render_md_table(["Metric", "Baseline", "This PR", "Delta"], lg_rows))
            else:
                sections.append(_render_md_table(["Metric", "Value"], lg_rows))

    lm0 = _lottie_asset_map(baseline)
    lm1 = _lottie_asset_map(head)
    if lm0 or lm1:
        lrows: List[List[str]] = []
        mib_div = 1024.0 * 1024.0
        entries = (
            _pair_lottie_entries(lm0, lm1)
            if head is not None
            else [(f"`{name}`", lm0[name], {}) for name in lm0]
        )
        for label, a0, a1 in entries:
            sz0 = _first_number(a0.get("size_bytes"))
            sz1 = _first_number(a1.get("size_bytes"))
            img0 = _first_number(a0.get("embedded_image_count"))
            j0 = _as_stat_value(a0.get("json_decode_ms"), "median")
            p0 = _as_stat_value(a0.get("lottie_parse_ms"), "median")
            t0 = _as_stat_value(_first_present(a0, "lottie_load_ms", "total_ms"), "median")
            t0_p95 = _as_stat_value(_first_present(a0, "lottie_load_ms", "total_ms"), "p95")
            if head is not None:
                t1 = _as_stat_value(_first_present(a1, "lottie_load_ms", "total_ms"), "median")
                lrows.append(
                    [
                        label,
                        format_value(sz0 / mib_div if sz0 is not None else None, "MiB", 2),
                        format_value(sz1 / mib_div if sz1 is not None else None, "MiB", 2),
                        format_delta(sz0, sz1),
                        format_value(t0, "ms", 1),
                        format_value(t1, "ms", 1),
                        format_delta(t0, t1),
                    ]
                )
            else:
                lrows.append(
                    [
                        label,
                        format_value(sz0 / mib_div if sz0 is not None else None, "MiB", 2),
                        format_value(img0, "int", 0) if img0 is not None else "—",
                        format_value(j0, "ms", 1),
                        format_value(p0, "ms", 1),
                        format_value(t0, "ms", 1),
                        format_value(t0_p95, "ms", 1),
                    ]
                )
        sections.append("\n#### Lottie Asset Decode Micro-Benchmark (`AssetLottie.load` incl. embedded images)\n")
        if head is not None:
            sections.append(
                _render_md_table(
                    ["Asset", "Base Size", "PR Size", "Size Delta", "Base Load Med", "PR Load Med", "Decode Delta"],
                    lrows,
                )
            )
        else:
            sections.append(
                _render_md_table(
                    ["Asset", "Size (MiB)", "Embedded Images", "JSON Decode Med", "Lottie Parse Med", "Full Load Med", "Full Load p95"],
                    lrows,
                )
            )

    return "\n".join(sections) if len(sections) > 1 else None


def _render_assets_breakdown(
    baseline: Dict[str, Any],
    head: Optional[Dict[str, Any]],
) -> Optional[str]:
    a0 = _dig(_codebase_section(baseline), "assets") or {}
    a1 = _dig(_codebase_section(head), "assets") or {}
    l0 = {
        item["name"]: item
        for item in a0.get("lottie_files", [])
        if isinstance(item, dict)
    }
    l1 = {
        item["name"]: item
        for item in a1.get("lottie_files", [])
        if isinstance(item, dict)
    }
    if not l0 and not l1:
        return None

    rows: List[List[str]] = []
    entries = (
        _pair_lottie_entries(l0, l1)
        if head is not None
        else [(f"`{name}`", l0[name], {}) for name in l0]
    )
    for label, item0, item1 in entries:
        b0 = item0.get("bytes")
        b1 = item1.get("bytes")
        mb0 = item0.get("mb")
        mb1 = item1.get("mb")
        if head is not None:
            rows.append(
                [
                    label,
                    format_value(b0, "int", 0),
                    format_value(mb0, "MB", 3),
                    format_value(b1, "int", 0),
                    format_value(mb1, "MB", 3),
                    format_delta(b0, b1),
                ]
            )
        else:
            rows.append(
                [
                    label,
                    format_value(b0, "int", 0),
                    format_value(mb0, "MB", 3),
                    format_value(item0.get("mib"), "MiB", 3),
                ]
            )

    if head is not None:
        table = _render_md_table(
            ["Lottie Asset", "Baseline Bytes", "Baseline MB", "This PR Bytes", "This PR MB", "Delta"],
            rows,
        )
    else:
        table = _render_md_table(
            ["Lottie Asset", "Bytes", "MB (SI)", "MiB (Binary)"],
            rows,
        )
    return f"### Lottie Assets Size Breakdown\n\n{table}"


def render_report(
    baseline: Dict[str, Any],
    *,
    base: Optional[Dict[str, Any]] = None,
    head: Optional[Dict[str, Any]] = None,
    goal_pct: float = -50.0,
) -> str:
    """Render the full Markdown benchmark report from baseline, optional PR base, and PR head JSONs."""
    is_comparison = head is not None or base is not None
    title = (
        "# Syrius Performance & Codebase Comparison Report"
        if is_comparison
        else "# Syrius Performance & Codebase Baseline Scorecard"
    )
    parts: List[str] = [title, "", "## Run & Environment Metadata", ""]
    parts.append(_format_env_line("Baseline", baseline))
    if base is not None:
        parts.append(_format_env_line("PR Base", base))
    if head is not None:
        parts.append(_format_env_line("This PR", head))

    perf_rows = _build_performance_delta_rows(
        baseline, base, head, goal_pct=goal_pct
    )
    parts.extend(["", "## Performance Delta Table", ""])
    if perf_rows:
        if is_comparison:
            parts.append(
                _render_md_table(
                    [
                        "Metric",
                        "Baseline",
                        "PR Base",
                        "This PR",
                        "PR Delta",
                        "Cumulative vs. Baseline",
                        f"Goal ({goal_pct:g}%)",
                    ],
                    perf_rows,
                )
            )
        else:
            parts.append(
                _render_md_table(
                    ["Metric", "Baseline", f"Goal ({goal_pct:g}%)"],
                    [[r[0], r[1], r[6]] for r in perf_rows],
                )
            )
    else:
        parts.append("_No performance benchmark metrics found in input JSON._")

    trim_rows = _build_codebase_trimming_rows(baseline, base, head)
    parts.extend(["", "## Codebase Trimming Table", ""])
    if trim_rows:
        if is_comparison:
            parts.append(
                _render_md_table(
                    [
                        "Metric",
                        "Baseline",
                        "PR Base",
                        "This PR",
                        "PR Delta",
                        "Cumulative vs. Baseline",
                    ],
                    trim_rows,
                )
            )
        else:
            parts.append(
                _render_md_table(
                    ["Metric", "Baseline"],
                    [[r[0], r[1]] for r in trim_rows],
                )
            )
        dev_ref = _dig(_codebase_section(baseline), "dart", "pre_pr_develop_reference")
        if isinstance(dev_ref, dict):
            ref_commit = dev_ref.get("commit", "6f8a7d227")
            ref_lib_hand = _dig(dev_ref, "scopes", "lib", "hand_written") or {}
            ref_lib_gen = _dig(dev_ref, "scopes", "lib", "generated") or {}
            ref_tool_hand = _dig(dev_ref, "scopes", "tool", "hand_written") or {}
            parts.append(
                f"\n_Pre-Stage-1 `develop@{ref_commit}` reference (before adding opt-in "
                f"perf tracing and `tool/benchmark/`): `{ref_lib_hand.get('loc', 153809):,}` "
                f"hand-written LOC across `{ref_lib_hand.get('files', 892):,}` files in `lib/`, "
                f"`{ref_lib_gen.get('loc', 17097):,}` generated LOC across "
                f"`{ref_lib_gen.get('files', 31):,}` files in `lib/`, and "
                f"`{ref_tool_hand.get('loc', 119):,}` hand-written LOC in `tool/`._"
            )
    else:
        parts.append("_No codebase metrics found in input JSON._")

    detail_blocks: List[str] = []
    for builder in (
        _render_cold_start_breakdown,
        _render_rpc_breakdown,
        _render_profile_frame_breakdown,
        _render_ui_micro_breakdown,
        _render_io_assets_breakdown,
        _render_assets_breakdown,
    ):
        blk = builder(baseline, head)
        if blk:
            detail_blocks.append(blk)

    if detail_blocks:
        parts.extend(["", "## Detailed Breakdowns", ""])
        parts.append("\n\n".join(detail_blocks))

    parts.extend(
        [
            "",
            "## Methodology & Limitations",
            "",
            "- **Debug JIT micro-benchmarks vs. `--release` / `--profile` AOT**: `rpc`, `ui_micro`, and `io_and_assets` run under `flutter test` (Dart VM JIT, headless `TestWidgetsFlutterBinding`, no GPU rasterization). Their timings are intended for deterministic before/after relative deltas; real AOT CPU/memory and Metal GPU frame timings come from `--release` cold-start runs and `--profile` `flutter drive`.",
            "- **Net vs. Gross cold start**: `SplashScreen` holds a fixed `Timer(composition.duration)` (~1,867 ms for `ic_anim_splash.json` / `ic_anim_splash.lottie`). On this PR, `InitUtils.initApp()` runs in parallel during the intro animation instead of after it, so `splash_init_app` overlaps the intro rather than adding to Net latency. The `-50%` cold-start goal targets **Net Cold Start** (`main_start -> access_ready` / `lock_ready` minus `splash_intro_wait`), while **Gross Cold Start** and **Outer Wall-Clock** remain tracked headline rows.",
            "- **Simulated RPC clock**: RPC scenarios (`S1`, `S2`, `S3`) run against `BenchmarkFakeWsClient` under Flutter's `FakeAsync` clock with synthetic `20 ms/RPC` delay and zero network/TLS/DNS jitter. Latency rows are labeled `Simulated latency @ 20 ms/RPC`; primary S2 goals target RPC and duplicate counts.",
            "- **Warm OS disk / page cache**: Cold-start measurements discard 1 warmup launch and run 7 sequential launches on a live workstation; dyld shared cache and asset pages are warm in OS RAM (measuring warm-cache process cold start rather than post-reboot cold disk reads).",
            "- **macOS isolation limits (`HOME` + `CFFIXED_USER_HOME`)**: Each cold-start run sets both `HOME` and `CFFIXED_USER_HOME` to a fresh `tempfile.mkdtemp` directory (isolating `~/Library/znn`, `NSHomeDirectory()`, and Application Support). macOS Keychain items, `NSUserDefaults` (`cfprefsd`), and host `TMPDIR` are not sandboxed per run.",
            "- **Returning-user unlock boundary**: The returning-user cold-start suite (`--exit-after lock_ready`) generates a synthetic non-secret dummy keystore and Hive preferences at benchmark time inside each isolated temp `HOME` to measure startup through `LockTabChild` wallet discovery and first paint. Interactive Argon2id password entry and live node unlock are not automated in the cold-start binary runner (post-unlock RPC fan-out is measured in `rpc_benchmark_test.dart` S1).",
            "- **Frame budget & binary units**: `--profile` dropped-frame counts use the **60 Hz reference frame budget (`16.67 ms`)** (120 Hz ProMotion displays have an `8.33 ms` refresh interval). Memory, `.app` bundle, and asset tables use binary **MiB** (`1,048,576` bytes); SI **MB** (`1,000,000` bytes) is explicitly labeled `MB (SI)` where shown.",
            "- **Test-binding ambient animation gating**: Production ambient animations (`SyriusHeroBanner`, `_PulsingStatusDot`, `_HiddenBalanceEye`, plasma animations) are gated on `WidgetsBinding.instance is WidgetsFlutterBinding`, so `flutter test` and `IntegrationTestWidgetsFlutterBinding` (`flutter drive`) run with ambient animations disabled, and `fullyLive` latches vsync frames after any scheduled frame. `dashboard_idle_2s` is therefore tracked for regression awareness rather than as a `-50%` goal row.",
            "- **dotLottie (`.lottie`) & 680px Retina raster resampling**: Pure-vector Lotties (`welcome`, `map`, `eye`) are losslessly minified and ZIP-packaged as `.lottie` archives; raster-flipbook Lotties (`pillar`, `sentinel`, `zts`) are resampled from `1000×1000` PNGs to `680×680` (2× Retina native resolution for the `340px` success heroes) preserving full alpha transparency and exact `800×800` composition bounds; `ic_anim_splash.lottie` deduplicates the 5 trailing hold frames (`56 → 51`), tightly crops per-frame black margins over a `#000000` backdrop layer in exact `2560×1440` composition bounds, keeps the resting Lock/Splash wordmark frame (`image_50`) at native `1.0×` `4:4:4` JPEG resolution (`1040×112`), and encodes motion frames `0..49` at `0.625×` (`1600×900` equiv) `4:4:4` chroma-preserving JPEG (matching `develop`'s `4:4:4` chroma for thin neon line art and exceeding 2× Retina on the `640×360` Lock banner). In comparisons, `compare_baseline.py` pairs exact filenames first and falls back to shared filename stems (`.json` → `.lottie`), and `io_and_assets` emits `null` (`—`) for raw UTF-8 `json_decode_ms` on binary `.lottie` archives.",
            "",
            "## How to Reproduce",
            "",
            "Run the complete benchmark suite on any branch (macOS `--release` first-run + returning-user cold start, codebase/bundle metrics, RPC, UI micro, logger/Lottie, and macOS `--profile` Metal frame timings):",
            "",
            "```bash",
            "# Capture a fresh snapshot on the current branch and compare against the committed baseline:",
            "python3 tool/benchmark/run_all.py \\",
            "  --out /tmp/syrius_bench_head.json \\",
            "  --markdown-out /tmp/syrius_bench_delta.md \\",
            "  --baseline docs/performance/baseline.json",
            "",
            "# Regenerate the committed baseline JSON and scorecard:",
            "python3 tool/benchmark/run_all.py \\",
            "  --out docs/performance/baseline.json \\",
            "  --markdown-out docs/performance/README.md",
            "```",
            "",
            "Run individual benchmark components:",
            "",
            "```bash",
            "# 1a. Isolated macOS --release first-run cold-start benchmark (1 warmup + 7 measured runs):",
            "python3 tool/benchmark/run_cold_start.py --mode release --runs 7 --warmup 1 --exit-after access_ready --verbose",
            "",
            "# 1b. Isolated macOS --release returning-user cold-start benchmark (synthetic dummy keystore -> lock_ready):",
            "python3 tool/benchmark/run_cold_start.py --mode release --runs 7 --warmup 1 --exit-after lock_ready --returning-user --verbose",
            "",
            "# 2. Codebase, dependency, asset, and macOS .app bundle metrics:",
            "python3 tool/benchmark/codebase_metrics.py --auto-app-path",
            "",
            "# 3. Deterministic RPC benchmarks (S1 post-unlock, S2 address switch & tab round-trip, S3 idle poll budget):",
            "flutter test -r expanded tool/benchmark/rpc_benchmark_test.dart",
            "",
            "# 4. UI micro-benchmarks (pointer burst LockBloc/timer churn + 5 widget rebuild scenarios):",
            "flutter test -r expanded tool/benchmark/ui_micro_benchmark_test.dart",
            "",
            "# 5. Logger (SyriusFileLogSink) & Lottie (AssetLottie.load) micro-benchmarks:",
            "flutter test -r expanded tool/benchmark/io_and_assets_benchmark_test.dart",
            "",
            "# 6. Real macOS --profile Metal UI frame timings via flutter drive:",
            "flutter drive -d macos --profile \\",
            "  --driver=integration_test/benchmarks/driver.dart \\",
            "  --target=integration_test/benchmarks/ui_frame_timing_benchmark_test.dart",
            "",
            "# 7. Render a 2-way or 3-way Markdown delta report from saved JSON snapshots:",
            "python3 tool/benchmark/compare_baseline.py \\",
            "  --baseline docs/performance/baseline.json \\",
            "  --base /tmp/syrius_bench_base.json \\",
            "  --head /tmp/syrius_bench_head.json \\",
            "  --out /tmp/syrius_bench_delta.md",
            "```",
        ]
    )

    return "\n".join(parts).rstrip() + "\n"


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Compare Syrius benchmark snapshots and render Markdown delta scorecards."
    )
    parser.add_argument(
        "--baseline",
        type=Path,
        required=True,
        help="Path to the original baseline JSON snapshot.",
    )
    parser.add_argument(
        "--base",
        type=Path,
        default=None,
        help="Optional path to the PR base branch JSON snapshot.",
    )
    parser.add_argument(
        "--head",
        type=Path,
        default=None,
        help="Optional path to this PR head JSON snapshot.",
    )
    parser.add_argument(
        "--out",
        type=Path,
        default=None,
        help="Optional Markdown output file path.",
    )
    parser.add_argument(
        "--goal-pct",
        type=float,
        default=-50.0,
        help="Target reduction percentage for performance metrics (default: -50.0).",
    )
    parser.add_argument(
        "--quiet",
        action="store_true",
        help="Do not print Markdown report to stdout (useful with --out).",
    )
    return parser


def main(argv: Optional[List[str]] = None) -> int:
    parser = build_arg_parser()
    args = parser.parse_args(argv)

    for flag, path in (
        ("--baseline", args.baseline),
        ("--base", args.base),
        ("--head", args.head),
    ):
        if path is not None and not path.is_file():
            print(f"ERROR: {flag} file not found: {path}", file=sys.stderr)
            return 2

    baseline_data = _load_json(args.baseline)
    base_data = _load_json(args.base) if args.base is not None else None
    head_data = _load_json(args.head) if args.head is not None else None

    report = render_report(
        baseline_data,
        base=base_data,
        head=head_data,
        goal_pct=args.goal_pct,
    )

    if args.out is not None:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        args.out.write_text(report, encoding="utf-8")

    if not args.quiet:
        sys.stdout.write(report)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
