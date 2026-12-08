#!/usr/bin/env python3
"""Validate assets/community-nodes.json for Syrius CI and release builds.

Enforces the same remote-node URL policy as Dart's
`InputValidators.isValidNodeUrl(node, allowLoopbackWs: false)`:
- JSON array containing at least one entry
- Every entry is a trimmed string with no whitespace or control characters
- Encrypted `wss://` scheme only (never plaintext `ws://`)
- Valid RFC 1123 hostname, IPv4 literal, or bracketed IPv6 literal
- Explicit port in 1..65535
- No userinfo, path, query, or fragment
- No duplicate entries (case-insensitive)
"""

from __future__ import annotations

import argparse
import ipaddress
import json
from pathlib import Path
import re
import sys
from typing import Any
from urllib.parse import urlsplit

_HOSTNAME_RE = re.compile(
    r"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
    r"(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$"
)
_DEFAULT_RELATIVE_PATH = Path("assets/community-nodes.json")


def _validate_port(port_str: str) -> str | None:
    if not port_str or not port_str.isascii() or not port_str.isdigit():
        return "port must be an explicit integer in 1..65535"
    port = int(port_str)
    if port < 1 or port > 65535 or port_str != str(port):
        return f"port {port_str!r} is out of valid range 1..65535"
    return None


def _validate_host(host: str, *, is_ipv6: bool) -> str | None:
    if not host:
        return "host must not be empty"
    if is_ipv6:
        if "%" in host:
            return "IPv6 zone identifiers are not permitted"
        try:
            ipaddress.IPv6Address(host)
        except ValueError:
            return f"invalid IPv6 host {host!r}"
        return None

    labels = host.split(".")
    if all(label.isascii() and label.isdigit() for label in labels):
        try:
            ipaddress.IPv4Address(host)
        except ValueError:
            return f"invalid IPv4 host {host!r}"
        return None

    if len(host) > 253 or _HOSTNAME_RE.match(host) is None:
        return f"invalid hostname {host!r}"
    return None


def validate_community_node_url(entry: Any) -> str | None:
    """Return an error reason if *entry* is not a valid `wss://host:port` URL."""
    if not isinstance(entry, str):
        return f"entry must be a string, got {type(entry).__name__}"
    if not entry:
        return "entry must not be empty"
    if entry != entry.strip() or any(
        ch.isspace() or ord(ch) < 0x20 for ch in entry
    ):
        return "entry must not contain whitespace or control characters"
    if "?" in entry or "#" in entry:
        return "query strings and fragments are not permitted"
    if not entry.startswith("wss://"):
        return "URL must start with lowercase 'wss://'"

    try:
        parsed = urlsplit(entry)
    except ValueError as exc:
        return f"malformed URL: {exc}"

    if parsed.scheme != "wss":
        return f"scheme must be wss://, got {parsed.scheme!r}"
    if parsed.path:
        return f"path is not permitted, got {parsed.path!r}"
    if parsed.query or parsed.fragment:
        return "query strings and fragments are not permitted"

    netloc = parsed.netloc
    if not netloc:
        return "missing authority (host:port)"
    if "@" in netloc:
        return "userinfo is not permitted in node URLs"

    if netloc.startswith("["):
        closing = netloc.find("]")
        if closing == -1:
            return "unterminated IPv6 host literal"
        host = netloc[1:closing]
        rest = netloc[closing + 1 :]
        if not rest.startswith(":"):
            return "explicit port is required"
        port_str = rest[1:]
        is_ipv6 = True
    else:
        if ":" not in netloc:
            return "explicit port is required"
        host, port_str = netloc.rsplit(":", 1)
        if ":" in host:
            return "IPv6 host literals must be enclosed in brackets"
        is_ipv6 = False

    host_error = _validate_host(host, is_ipv6=is_ipv6)
    if host_error is not None:
        return host_error

    port_error = _validate_port(port_str)
    if port_error is not None:
        return port_error

    return None


def validate_community_nodes_data(data: Any) -> list[str]:
    """Validate parsed JSON data and return a list of human-readable errors."""
    if not isinstance(data, list):
        return [f"expected a JSON array, got {type(data).__name__}"]
    if not data:
        return ["community node list must not be empty"]

    errors: list[str] = []
    seen: set[str] = set()
    for idx, entry in enumerate(data):
        error = validate_community_node_url(entry)
        if error is not None:
            errors.append(f"entry[{idx}] ({entry!r}): {error}")
            continue
        key = entry.lower()
        if key in seen:
            errors.append(f"entry[{idx}] ({entry!r}): duplicate node URL")
        else:
            seen.add(key)
    return errors


def validate_community_nodes_file(path: Path) -> list[str]:
    """Read and validate a community-nodes JSON file, returning error strings."""
    try:
        raw = path.read_text(encoding="utf-8")
    except OSError as exc:
        return [f"failed to read {path}: {exc}"]
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        return [f"invalid JSON in {path}: {exc}"]
    return validate_community_nodes_data(data)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Validate assets/community-nodes.json entries."
    )
    parser.add_argument(
        "--path",
        type=Path,
        default=_DEFAULT_RELATIVE_PATH,
        help="Path to community-nodes.json (default: assets/community-nodes.json)",
    )
    args = parser.parse_args(argv)

    errors = validate_community_nodes_file(args.path)
    if errors:
        for err in errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    data = json.loads(args.path.read_text(encoding="utf-8"))
    print(f"OK: validated {len(data)} community node(s) in {args.path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
