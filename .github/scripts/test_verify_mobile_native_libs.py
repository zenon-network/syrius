#!/usr/bin/env python3
"""Unit tests for verify_mobile_native_libs.py."""

from __future__ import annotations

import hashlib
import json
import pathlib
import struct
import sys
import tempfile
import unittest

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

import verify_mobile_native_libs as verifier


def _make_minimal_elf64(pt_load_alignments: list[int]) -> bytes:
    """Build a minimal valid little-endian ELF64 binary with PT_LOAD segments."""
    e_phoff = 64
    e_phentsize = 56
    e_phnum = len(pt_load_alignments)
    ehdr = bytearray(64)
    ehdr[0:4] = b"\x7fELF"
    ehdr[4] = 2  # ELFCLASS64
    ehdr[5] = 1  # ELFDATA2LSB
    ehdr[6] = 1  # EV_CURRENT
    struct.pack_into("<Q", ehdr, 32, e_phoff)
    struct.pack_into("<HH", ehdr, 54, e_phentsize, e_phnum)

    phdrs = bytearray()
    for align in pt_load_alignments:
        phdr = bytearray(56)
        struct.pack_into("<I", phdr, 0, verifier.PT_LOAD)
        struct.pack_into("<Q", phdr, 48, align)
        phdrs.extend(phdr)
    return bytes(ehdr + phdrs)


def _make_minimal_macho64() -> bytes:
    return b"\xcf\xfa\xed\xfe" + b"\x00" * 60


class VerifyMobileNativeLibsTests(unittest.TestCase):
    def _create_valid_fixture(self, root: pathlib.Path) -> None:
        android_dir = root / verifier.ANDROID_DIR_RELPATH
        so_path = android_dir / "arm64-v8a" / "libpow_links.so"
        so_path.parent.mkdir(parents=True, exist_ok=True)
        elf_bytes = _make_minimal_elf64([0x4000, 0x4000])
        so_path.write_bytes(elf_bytes)

        android_manifest = {
            "platform": "android",
            "libraries": [
                {
                    "name": "libpow_links.so",
                    "repository": "zenon-network/znn-pow-links-cpp",
                    "releaseTag": "v0.1.0",
                    "commitSha": "c7ee2cab",
                    "abis": [
                        {
                            "abi": "arm64-v8a",
                            "path": "arm64-v8a/libpow_links.so",
                            "sha256": hashlib.sha256(elf_bytes).hexdigest(),
                            "sizeBytes": len(elf_bytes),
                            "ptLoadAlignments": ["0x4000", "0x4000"],
                        }
                    ],
                }
            ],
        }
        (root / verifier.ANDROID_MANIFEST_RELPATH).write_text(
            json.dumps(android_manifest), encoding="utf-8"
        )

        ios_dir = root / verifier.IOS_DIR_RELPATH
        slice_rel = "pow_links.xcframework/ios-arm64/pow_links.framework/pow_links"
        slice_path = ios_dir / slice_rel
        slice_path.parent.mkdir(parents=True, exist_ok=True)
        macho_bytes = _make_minimal_macho64()
        slice_path.write_bytes(macho_bytes)
        (ios_dir / "zenon_native_libs.podspec").write_text("# podspec\n", encoding="utf-8")

        ios_manifest = {
            "platform": "ios",
            "frameworks": [
                {
                    "name": "pow_links",
                    "xcframework": "pow_links.xcframework",
                    "repository": "zenon-network/znn-pow-links-cpp",
                    "releaseTag": "v0.1.0",
                    "commitSha": "c7ee2cab",
                    "slices": [
                        {
                            "libraryIdentifier": "ios-arm64",
                            "binaryPath": slice_rel,
                            "architectures": ["arm64"],
                            "sha256": hashlib.sha256(macho_bytes).hexdigest(),
                            "sizeBytes": len(macho_bytes),
                        }
                    ],
                }
            ],
        }
        (root / verifier.IOS_MANIFEST_RELPATH).write_text(
            json.dumps(ios_manifest), encoding="utf-8"
        )

    def test_repo_committed_manifests_pass(self) -> None:
        repo_root = SCRIPT_DIR.parent.parent
        android_count, ios_count = verifier.verify_mobile_native_libs(repo_root)
        self.assertEqual(android_count, 6)
        self.assertEqual(ios_count, 4)

    def test_valid_fixture_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._create_valid_fixture(root)
            self.assertEqual(verifier.verify_mobile_native_libs(root), (1, 1))

    def test_rejects_4kb_android_pt_load_alignment(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._create_valid_fixture(root)
            so_path = root / verifier.ANDROID_DIR_RELPATH / "arm64-v8a" / "libpow_links.so"
            bad_elf = _make_minimal_elf64([0x1000, 0x4000])
            so_path.write_bytes(bad_elf)
            manifest_path = root / verifier.ANDROID_MANIFEST_RELPATH
            data = json.loads(manifest_path.read_text(encoding="utf-8"))
            data["libraries"][0]["abis"][0]["sha256"] = hashlib.sha256(bad_elf).hexdigest()
            data["libraries"][0]["abis"][0]["sizeBytes"] = len(bad_elf)
            data["libraries"][0]["abis"][0]["ptLoadAlignments"] = ["0x1000", "0x4000"]
            manifest_path.write_text(json.dumps(data), encoding="utf-8")

            with self.assertRaisesRegex(
                verifier.MobileNativeLibsVerificationError, "16 KB"
            ):
                verifier.verify_android_manifest(root)

    def test_rejects_android_sha256_mismatch(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._create_valid_fixture(root)
            manifest_path = root / verifier.ANDROID_MANIFEST_RELPATH
            data = json.loads(manifest_path.read_text(encoding="utf-8"))
            data["libraries"][0]["abis"][0]["sha256"] = "0" * 64
            manifest_path.write_text(json.dumps(data), encoding="utf-8")

            with self.assertRaisesRegex(
                verifier.MobileNativeLibsVerificationError, "SHA-256 mismatch"
            ):
                verifier.verify_android_manifest(root)

    def test_rejects_untracked_android_so(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._create_valid_fixture(root)
            extra = root / verifier.ANDROID_DIR_RELPATH / "arm64-v8a" / "librogue.so"
            extra.write_bytes(_make_minimal_elf64([0x4000]))

            with self.assertRaisesRegex(
                verifier.MobileNativeLibsVerificationError, "Untracked"
            ):
                verifier.verify_android_manifest(root)

    def test_rejects_invalid_ios_macho_magic(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            self._create_valid_fixture(root)
            slice_path = (
                root
                / verifier.IOS_DIR_RELPATH
                / "pow_links.xcframework/ios-arm64/pow_links.framework/pow_links"
            )
            bad_bytes = b"NOTM" + b"\x00" * 60
            slice_path.write_bytes(bad_bytes)
            manifest_path = root / verifier.IOS_MANIFEST_RELPATH
            data = json.loads(manifest_path.read_text(encoding="utf-8"))
            data["frameworks"][0]["slices"][0]["sha256"] = hashlib.sha256(
                bad_bytes
            ).hexdigest()
            data["frameworks"][0]["slices"][0]["sizeBytes"] = len(bad_bytes)
            manifest_path.write_text(json.dumps(data), encoding="utf-8")

            with self.assertRaisesRegex(
                verifier.MobileNativeLibsVerificationError, "Mach-O"
            ):
                verifier.verify_ios_manifest(root)

    def test_rejects_pr_diff_without_manifest_update(self) -> None:
        with self.assertRaisesRegex(
            verifier.MobileNativeLibsVerificationError,
            "without updating",
        ):
            verifier.verify_pr_diff_updates_manifests(
                [f"{verifier.ANDROID_DIR_RELPATH}/arm64-v8a/libpow_links.so"]
            )
        with self.assertRaisesRegex(
            verifier.MobileNativeLibsVerificationError,
            "without updating",
        ):
            verifier.verify_pr_diff_updates_manifests(
                [
                    f"{verifier.IOS_DIR_RELPATH}/"
                    "pow_links.xcframework/ios-arm64/pow_links.framework/pow_links"
                ]
            )
        # Co-updated manifests pass cleanly
        verifier.verify_pr_diff_updates_manifests(
            [
                f"{verifier.ANDROID_DIR_RELPATH}/arm64-v8a/libpow_links.so",
                verifier.ANDROID_MANIFEST_RELPATH,
                f"{verifier.IOS_DIR_RELPATH}/"
                "pow_links.xcframework/ios-arm64/pow_links.framework/pow_links",
                verifier.IOS_MANIFEST_RELPATH,
            ]
        )


if __name__ == "__main__":
    unittest.main()
