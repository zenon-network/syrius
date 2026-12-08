#!/usr/bin/env python3
"""Unit tests for .github/scripts/verify_release_assets.py."""

from __future__ import annotations

import hashlib
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import verify_release_assets as vra  # noqa: E402


def _write_release_dir(
    root: Path, archives: dict[str, bytes]
) -> dict[str, str]:
    releases_dir = root / "releases"
    releases_dir.mkdir(parents=True, exist_ok=True)
    hashes: dict[str, str] = {}
    lines: list[str] = []
    for name, content in sorted(archives.items()):
        (releases_dir / name).write_bytes(content)
        digest = hashlib.sha256(content).hexdigest()
        hashes[name] = digest
        lines.append(f"{digest}  {name}")
    checksums_bytes = ("\n".join(lines) + "\n").encode("utf-8")
    (releases_dir / vra.CHECKSUMS_FILENAME).write_bytes(checksums_bytes)
    hashes[vra.CHECKSUMS_FILENAME] = hashlib.sha256(checksums_bytes).hexdigest()
    return hashes


class VerifyReleaseAssetsTest(unittest.TestCase):
    def test_fresh_release_stages_all_archives_and_checksums(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_release_dir(
                root,
                {
                    "syrius-alphanet-linux-amd64.zip": b"linux-v1",
                    "syrius-alphanet-macos-universal.dmg": b"macos-v1",
                    "syrius-alphanet-windows-amd64.zip": b"win-v1",
                },
            )
            archive_stage = root / "stage-archives"
            checksum_stage = root / "stage-checksums"

            staged_archives, staged_checksums = (
                vra.verify_and_stage_release_assets(
                    releases_dir=root / "releases",
                    archive_staging_dir=archive_stage,
                    checksum_staging_dir=checksum_stage,
                    existing_release=None,
                    remote_sha256_loader=lambda _: self.fail("must not be called"),
                )
            )

            self.assertEqual(
                staged_archives,
                [
                    "syrius-alphanet-linux-amd64.zip",
                    "syrius-alphanet-macos-universal.dmg",
                    "syrius-alphanet-windows-amd64.zip",
                ],
            )
            self.assertEqual(staged_checksums, [vra.CHECKSUMS_FILENAME])
            self.assertTrue((checksum_stage / vra.CHECKSUMS_FILENAME).is_file())

    def test_partial_release_with_matching_artifacts_resumes_missing_only(
        self,
    ) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            hashes = _write_release_dir(
                root,
                {
                    "syrius-alphanet-linux-amd64.zip": b"linux-v1",
                    "syrius-alphanet-macos-universal.dmg": b"macos-v1",
                    "syrius-alphanet-windows-amd64.zip": b"win-v1",
                },
            )
            existing_release = {
                "assets": [
                    {
                        "name": "syrius-alphanet-linux-amd64.zip",
                        "digest": f"sha256:{hashes['syrius-alphanet-linux-amd64.zip']}",
                    }
                ]
            }

            staged_archives, staged_checksums = (
                vra.verify_and_stage_release_assets(
                    releases_dir=root / "releases",
                    archive_staging_dir=root / "stage-archives",
                    checksum_staging_dir=root / "stage-checksums",
                    existing_release=existing_release,
                    remote_sha256_loader=vra.fetch_remote_asset_sha256,
                )
            )

            self.assertEqual(
                staged_archives,
                [
                    "syrius-alphanet-macos-universal.dmg",
                    "syrius-alphanet-windows-amd64.zip",
                ],
            )
            self.assertEqual(staged_checksums, [vra.CHECKSUMS_FILENAME])

    def test_rejects_rebuilt_archives_when_published_checksums_differ(
        self,
    ) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_release_dir(
                root,
                {
                    "syrius-alphanet-linux-amd64.zip": b"linux-rebuilt-v2",
                    "syrius-alphanet-macos-universal.dmg": b"macos-rebuilt-v2",
                    "syrius-alphanet-windows-amd64.zip": b"win-rebuilt-v2",
                },
            )
            old_checksums_hash = hashlib.sha256(b"old-checksums").hexdigest()
            existing_release = {
                "assets": [
                    {
                        "name": vra.CHECKSUMS_FILENAME,
                        "digest": f"sha256:{old_checksums_hash}",
                    }
                ]
            }
            archive_stage = root / "stage-archives"
            checksum_stage = root / "stage-checksums"

            with self.assertRaises(vra.ReleaseAssetConflictError):
                vra.verify_and_stage_release_assets(
                    releases_dir=root / "releases",
                    archive_staging_dir=archive_stage,
                    checksum_staging_dir=checksum_stage,
                    existing_release=existing_release,
                    remote_sha256_loader=vra.fetch_remote_asset_sha256,
                )

            self.assertFalse(archive_stage.exists())
            self.assertFalse(checksum_stage.exists())

    def test_rejects_mismatched_published_archive_before_staging(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_release_dir(
                root,
                {
                    "syrius-alphanet-linux-amd64.zip": b"linux-rebuilt-v2",
                    "syrius-alphanet-macos-universal.dmg": b"macos-v1",
                    "syrius-alphanet-windows-amd64.zip": b"win-v1",
                },
            )
            existing_release = {
                "assets": [
                    {
                        "name": "syrius-alphanet-linux-amd64.zip",
                        "digest": f"sha256:{hashlib.sha256(b'linux-v1').hexdigest()}",
                    }
                ]
            }

            with self.assertRaises(vra.ReleaseAssetConflictError):
                vra.verify_and_stage_release_assets(
                    releases_dir=root / "releases",
                    archive_staging_dir=root / "stage-archives",
                    checksum_staging_dir=root / "stage-checksums",
                    existing_release=existing_release,
                    remote_sha256_loader=vra.fetch_remote_asset_sha256,
                )

    def test_complete_identical_release_stages_nothing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            hashes = _write_release_dir(
                root,
                {
                    "syrius-alphanet-linux-amd64.zip": b"linux-v1",
                    "syrius-alphanet-macos-universal.dmg": b"macos-v1",
                    "syrius-alphanet-windows-amd64.zip": b"win-v1",
                },
            )
            existing_release = {
                "assets": [
                    {"name": name, "digest": f"sha256:{digest}"}
                    for name, digest in hashes.items()
                ]
            }

            staged_archives, staged_checksums = (
                vra.verify_and_stage_release_assets(
                    releases_dir=root / "releases",
                    archive_staging_dir=root / "stage-archives",
                    checksum_staging_dir=root / "stage-checksums",
                    existing_release=existing_release,
                    remote_sha256_loader=vra.fetch_remote_asset_sha256,
                )
            )

            self.assertEqual(staged_archives, [])
            self.assertEqual(staged_checksums, [])

    def test_main_writes_github_outputs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            _write_release_dir(
                root,
                {
                    "syrius-alphanet-linux-amd64.zip": b"linux-v1",
                },
            )
            gh_output = root / "gh_output.txt"
            with mock.patch.object(
                vra, "fetch_existing_release", return_value=None
            ):
                rc = vra.main(
                    [
                        "--repo",
                        "zenon-network/syrius",
                        "--tag",
                        "v1.0.0",
                        "--releases-dir",
                        str(root / "releases"),
                        "--archive-staging-dir",
                        str(root / "stage-archives"),
                        "--checksum-staging-dir",
                        str(root / "stage-checksums"),
                        "--github-output",
                        str(gh_output),
                    ]
                )
            self.assertEqual(rc, 0)
            output_text = gh_output.read_text(encoding="utf-8")
            self.assertIn("has_archive_uploads=true\n", output_text)
            self.assertIn("has_checksum_upload=true\n", output_text)


if __name__ == "__main__":
    unittest.main()
