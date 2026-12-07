#!/usr/bin/env python3
"""Pre-upload release asset verification and staging for syrius_builder.yml.

Prevents mixed-build assets when retrying a partial GitHub release while
keeping already-published release assets strictly immutable:

- Computes SHA-256 digests for all local release artifacts and verifies that
  SHA256CHECKSUMS.txt matches every local archive.
- Queries the GitHub Releases API for the target tag:
  * If no release exists yet (HTTP 404), stages all local archives and
    SHA256CHECKSUMS.txt for upload.
  * If a release already exists (HTTP 200), compares every overlapping remote
    asset (including SHA256CHECKSUMS.txt) by SHA-256 against the local build
    output. Any mismatch aborts with exit code 1 before staging or uploading
    anything.
  * Matching remote assets are treated as already published and excluded from
    staging so only missing matching assets are uploaded, preserving asset
    immutability.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Callable

CHECKSUMS_FILENAME = "SHA256CHECKSUMS.txt"
SHA256_HEX_RE = re.compile(r"^[0-9a-f]{64}$")
CHECKSUM_LINE_RE = re.compile(r"^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$")


class ReleaseAssetConflictError(RuntimeError):
    """Raised when existing remote release assets conflict with local build."""


class _NoAuthCrossHostRedirectHandler(urllib.request.HTTPRedirectHandler):
    """Strips Authorization header when GitHub redirects asset downloads to S3."""

    def redirect_request(
        self,
        req: urllib.request.Request,
        fp: Any,
        code: int,
        msg: str,
        headers: Any,
        newurl: str,
    ) -> urllib.request.Request | None:
        redirected = super().redirect_request(req, fp, code, msg, headers, newurl)
        if redirected is None:
            return None
        old_host = urllib.parse.urlparse(req.full_url).netloc.lower()
        new_host = urllib.parse.urlparse(newurl).netloc.lower()
        if old_host != new_host:
            redirected.remove_header("Authorization")
            redirected.headers.pop("Authorization", None)
            redirected.unredirected_hdrs.pop("Authorization", None)
        return redirected


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest().lower()


def parse_checksums_file(path: Path) -> dict[str, str]:
    parsed: dict[str, str] = {}
    for line_no, raw_line in enumerate(
        path.read_text(encoding="utf-8").splitlines(), start=1
    ):
        line = raw_line.strip()
        if not line:
            continue
        match = CHECKSUM_LINE_RE.match(line)
        if not match:
            raise ValueError(
                f"Malformed checksum line {line_no} in {path.name}: {raw_line!r}"
            )
        digest_hex = match.group(1).lower()
        filename = Path(match.group(2).strip()).name
        if filename in parsed:
            raise ValueError(
                f"Duplicate checksum entry for {filename!r} in {path.name}"
            )
        parsed[filename] = digest_hex
    return parsed


def load_and_verify_local_assets(releases_dir: Path) -> tuple[dict[str, Path], dict[str, str]]:
    if not releases_dir.is_dir():
        raise ValueError(f"Releases directory does not exist: {releases_dir}")

    local_files: dict[str, Path] = {
        p.name: p for p in sorted(releases_dir.iterdir()) if p.is_file()
    }
    if CHECKSUMS_FILENAME not in local_files:
        raise ValueError(f"Missing {CHECKSUMS_FILENAME} in {releases_dir}")

    archives = {
        name: path
        for name, path in local_files.items()
        if name != CHECKSUMS_FILENAME
    }
    if not archives:
        raise ValueError(f"No release archives found in {releases_dir}")

    local_hashes = {name: sha256_file(path) for name, path in local_files.items()}
    checksums = parse_checksums_file(local_files[CHECKSUMS_FILENAME])

    if set(checksums.keys()) != set(archives.keys()):
        raise ValueError(
            f"{CHECKSUMS_FILENAME} entries {sorted(checksums.keys())} do not "
            f"match local archives {sorted(archives.keys())}"
        )

    for name, expected_hash in checksums.items():
        if local_hashes[name] != expected_hash:
            raise ValueError(
                f"Local archive {name} SHA-256 ({local_hashes[name]}) does not "
                f"match {CHECKSUMS_FILENAME} ({expected_hash})"
            )

    return local_files, local_hashes


def _build_github_headers(
    token: str | None, *, accept: str = "application/vnd.github+json"
) -> dict[str, str]:
    headers = {
        "Accept": accept,
        "User-Agent": "syrius-release-verifier",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return headers


def fetch_existing_release(
    repo: str,
    tag: str,
    token: str | None = None,
    *,
    api_base: str = "https://api.github.com",
) -> dict[str, Any] | None:
    encoded_tag = urllib.parse.quote(tag, safe="")
    url = f"{api_base.rstrip('/')}/repos/{repo}/releases/tags/{encoded_tag}"
    req = urllib.request.Request(url, headers=_build_github_headers(token))
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as err:
        if err.code == 404:
            return None
        raise RuntimeError(
            f"GitHub API request for release tag {tag!r} failed with HTTP "
            f"{err.code}: {err.reason}"
        ) from err


def fetch_remote_asset_sha256(
    asset: dict[str, Any],
    token: str | None = None,
) -> str:
    raw_digest = asset.get("digest")
    if isinstance(raw_digest, str) and raw_digest.lower().startswith("sha256:"):
        candidate = raw_digest.split(":", 1)[1].strip().lower()
        if SHA256_HEX_RE.match(candidate):
            return candidate

    asset_url = asset.get("url")
    if not isinstance(asset_url, str) or not asset_url:
        raise RuntimeError(
            f"Remote asset {asset.get('name')!r} has neither a valid sha256 "
            "digest nor an API download url"
        )

    opener = urllib.request.build_opener(_NoAuthCrossHostRedirectHandler())
    req = urllib.request.Request(
        asset_url,
        headers=_build_github_headers(
            token, accept="application/octet-stream"
        ),
    )
    digest = hashlib.sha256()
    with opener.open(req, timeout=120) as resp:
        while True:
            chunk = resp.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest().lower()


def verify_and_stage_release_assets(
    *,
    releases_dir: Path,
    archive_staging_dir: Path,
    checksum_staging_dir: Path,
    existing_release: dict[str, Any] | None,
    remote_sha256_loader: Callable[[dict[str, Any]], str],
) -> tuple[list[str], list[str]]:
    """Verifies local vs remote assets and stages only missing matching files.

    Returns `(staged_archives, staged_checksums)`. Raises
    `ReleaseAssetConflictError` before touching staging directories if any
    existing remote asset conflicts with the local build.
    """
    local_files, local_hashes = load_and_verify_local_assets(releases_dir)

    published_names: set[str] = set()
    if existing_release is not None:
        raw_assets = existing_release.get("assets")
        if not isinstance(raw_assets, list):
            raise RuntimeError("GitHub release payload missing 'assets' list")

        remote_by_name: dict[str, dict[str, Any]] = {}
        for asset in raw_assets:
            if not isinstance(asset, dict):
                continue
            name = asset.get("name")
            if isinstance(name, str) and name:
                remote_by_name[name] = asset

        # Verify SHA256CHECKSUMS.txt first if already published: its digest
        # commits to the exact hashes of all archives in the release.
        check_order = [
            name
            for name in (
                [CHECKSUMS_FILENAME]
                + sorted(n for n in local_files if n != CHECKSUMS_FILENAME)
            )
            if name in remote_by_name
        ]
        for name in check_order:
            remote_hash = remote_sha256_loader(remote_by_name[name]).lower()
            local_hash = local_hashes[name]
            if remote_hash != local_hash:
                raise ReleaseAssetConflictError(
                    f"Existing release asset {name!r} has SHA-256 {remote_hash}, "
                    f"which conflicts with local build artifact SHA-256 "
                    f"{local_hash}. Refusing to mix assets from different "
                    "builds while preserving release immutability."
                )
            published_names.add(name)

    for staging_dir in (archive_staging_dir, checksum_staging_dir):
        if staging_dir.exists():
            shutil.rmtree(staging_dir)
        staging_dir.mkdir(parents=True, exist_ok=True)

    staged_archives: list[str] = []
    staged_checksums: list[str] = []

    for name in sorted(local_files):
        if name in published_names:
            continue
        if name == CHECKSUMS_FILENAME:
            shutil.copy2(local_files[name], checksum_staging_dir / name)
            staged_checksums.append(name)
        else:
            shutil.copy2(local_files[name], archive_staging_dir / name)
            staged_archives.append(name)

    return staged_archives, staged_checksums


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=(
            "Verify existing GitHub release assets against local build "
            "artifacts and stage only missing matching assets for upload."
        )
    )
    parser.add_argument("--repo", required=True, help="owner/repo")
    parser.add_argument("--tag", required=True, help="release tag name")
    parser.add_argument(
        "--releases-dir",
        type=Path,
        default=Path("releases"),
        help="directory containing built archives and SHA256CHECKSUMS.txt",
    )
    parser.add_argument(
        "--archive-staging-dir",
        type=Path,
        default=Path("releases-to-upload-archives"),
        help="output staging directory for missing archive files",
    )
    parser.add_argument(
        "--checksum-staging-dir",
        type=Path,
        default=Path("releases-to-upload-checksums"),
        help="output staging directory for SHA256CHECKSUMS.txt if missing",
    )
    parser.add_argument(
        "--github-output",
        type=Path,
        default=None,
        help="optional GITHUB_OUTPUT file path",
    )
    args = parser.parse_args(argv)

    token = os.environ.get("GITHUB_TOKEN") or None
    try:
        existing_release = fetch_existing_release(
            args.repo, args.tag, token=token
        )
        staged_archives, staged_checksums = verify_and_stage_release_assets(
            releases_dir=args.releases_dir,
            archive_staging_dir=args.archive_staging_dir,
            checksum_staging_dir=args.checksum_staging_dir,
            existing_release=existing_release,
            remote_sha256_loader=lambda asset: fetch_remote_asset_sha256(
                asset, token=token
            ),
        )
    except (ReleaseAssetConflictError, ValueError, RuntimeError) as err:
        print(f"ERROR: {err}", file=sys.stderr)
        return 1

    print(f"Staged archives to upload: {staged_archives}")
    print(f"Staged checksums to upload: {staged_checksums}")

    github_output = args.github_output or (
        Path(os.environ["GITHUB_OUTPUT"])
        if os.environ.get("GITHUB_OUTPUT")
        else None
    )
    if github_output is not None:
        with github_output.open("a", encoding="utf-8") as fh:
            fh.write(
                f"has_archive_uploads={'true' if staged_archives else 'false'}\n"
            )
            fh.write(
                f"has_checksum_upload={'true' if staged_checksums else 'false'}\n"
            )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
