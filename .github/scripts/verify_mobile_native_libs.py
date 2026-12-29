#!/usr/bin/env python3
"""Validate mobile native FFI binaries against their committed provenance manifests.

Checks both:
- Android: android/app/src/main/jniLibs/native_libs.manifest.json
  - Exact SHA-256 and byte-length match for every declared .so
  - ELF magic and ELF32/ELF64 PT_LOAD p_align verification (>= 0x4000 / 16 KB
    for Android 15+ compliance and exact match against manifest ptLoadAlignments)
  - No symlinks and no untracked .so files under jniLibs/
- iOS: ios/LocalPods/zenon_native_libs/native_libs.manifest.json
  - Exact SHA-256 and byte-length match for every declared xcframework slice binary
  - Mach-O / Universal Fat Mach-O magic verification
  - No symlinks and no untracked framework binaries under zenon_native_libs/
- Optional PR diff check (--base-ref): fails if files under either mobile native
  directory changed without co-updating its corresponding native_libs.manifest.json.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import pathlib
import struct
import subprocess
import sys
from typing import Any, Sequence

ANDROID_DIR_RELPATH = "android/app/src/main/jniLibs"
ANDROID_MANIFEST_RELPATH = f"{ANDROID_DIR_RELPATH}/native_libs.manifest.json"
IOS_DIR_RELPATH = "ios/LocalPods/zenon_native_libs"
IOS_MANIFEST_RELPATH = f"{IOS_DIR_RELPATH}/native_libs.manifest.json"

MIN_ANDROID_PT_LOAD_ALIGNMENT = 0x4000  # 16 KB Android 15+ requirement
ELF_MAGIC = b"\x7fELF"
PT_LOAD = 1
MACHO_MAGICS = (
    b"\xfe\xed\xfa\xce",  # MH_MAGIC (32-bit big-endian)
    b"\xce\xfa\xed\xfe",  # MH_CIGAM (32-bit little-endian)
    b"\xfe\xed\xfa\xcf",  # MH_MAGIC_64 (64-bit big-endian)
    b"\xcf\xfa\xed\xfe",  # MH_CIGAM_64 (64-bit little-endian)
    b"\xca\xfe\xba\xbe",  # FAT_MAGIC (universal big-endian)
    b"\xbe\xba\xfe\xca",  # FAT_CIGAM (universal little-endian)
    b"\xca\xfe\xba\xbf",  # FAT_MAGIC_64
    b"\xbf\xba\xfe\xca",  # FAT_CIGAM_64
)


class MobileNativeLibsVerificationError(RuntimeError):
    """Raised when mobile native library manifest or binary validation fails."""


def sha256_file(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def parse_elf_pt_load_alignments(path: pathlib.Path) -> list[int]:
    """Parse ELF32/ELF64 program headers and return p_align for every PT_LOAD segment."""
    data = path.read_bytes()
    if len(data) < 52 or data[:4] != ELF_MAGIC:
        raise MobileNativeLibsVerificationError(
            f"{path} is not a valid ELF binary (missing \\x7fELF magic)."
        )

    elf_class = data[4]  # 1 = ELF32, 2 = ELF64
    elf_data = data[5]   # 1 = little-endian, 2 = big-endian
    if elf_data == 1:
        endian = "<"
    elif elf_data == 2:
        endian = ">"
    else:
        raise MobileNativeLibsVerificationError(
            f"{path} has unknown ELF endianness byte: {elf_data}"
        )

    if elf_class == 1:
        # ELF32 header: e_phoff@28 (I), e_phentsize@42 (H), e_phnum@44 (H)
        e_phoff = struct.unpack_from(f"{endian}I", data, 28)[0]
        e_phentsize, e_phnum = struct.unpack_from(f"{endian}HH", data, 42)
        if e_phentsize < 32:
            raise MobileNativeLibsVerificationError(
                f"{path} has invalid ELF32 program header entry size: {e_phentsize}"
            )
    elif elf_class == 2:
        if len(data) < 64:
            raise MobileNativeLibsVerificationError(
                f"{path} is truncated for an ELF64 header."
            )
        # ELF64 header: e_phoff@32 (Q), e_phentsize@54 (H), e_phnum@56 (H)
        e_phoff = struct.unpack_from(f"{endian}Q", data, 32)[0]
        e_phentsize, e_phnum = struct.unpack_from(f"{endian}HH", data, 54)
        if e_phentsize < 56:
            raise MobileNativeLibsVerificationError(
                f"{path} has invalid ELF64 program header entry size: {e_phentsize}"
            )
    else:
        raise MobileNativeLibsVerificationError(
            f"{path} has unknown ELF class byte: {elf_class}"
        )

    if e_phnum == 0:
        raise MobileNativeLibsVerificationError(
            f"{path} has zero ELF program headers."
        )

    alignments: list[int] = []
    for idx in range(e_phnum):
        offset = e_phoff + idx * e_phentsize
        if offset + e_phentsize > len(data):
            raise MobileNativeLibsVerificationError(
                f"{path} program header {idx} extends past EOF."
            )
        p_type = struct.unpack_from(f"{endian}I", data, offset)[0]
        if p_type != PT_LOAD:
            continue
        if elf_class == 1:
            # Elf32_Phdr: p_align at offset 28 (I)
            p_align = struct.unpack_from(f"{endian}I", data, offset + 28)[0]
        else:
            # Elf64_Phdr: p_align at offset 48 (Q)
            p_align = struct.unpack_from(f"{endian}Q", data, offset + 48)[0]
        alignments.append(p_align)

    if not alignments:
        raise MobileNativeLibsVerificationError(
            f"{path} contains no PT_LOAD segments."
        )
    return alignments


def verify_macho_magic(path: pathlib.Path, relpath: str) -> None:
    """Ensure an iOS framework binary starts with a recognized Mach-O / Fat magic."""
    with path.open("rb") as handle:
        header = handle.read(4)
    if header not in MACHO_MAGICS:
        raise MobileNativeLibsVerificationError(
            f"{relpath} is not a recognized Mach-O/Fat binary (header={header.hex()})."
        )


def _load_json_manifest(path: pathlib.Path) -> dict[str, Any]:
    if path.is_symlink():
        raise MobileNativeLibsVerificationError(f"Manifest must not be a symlink: {path}")
    if not path.is_file():
        raise MobileNativeLibsVerificationError(f"Missing mobile native manifest: {path}")
    try:
        parsed = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise MobileNativeLibsVerificationError(
            f"Failed parsing manifest {path}: {exc}"
        ) from exc
    if not isinstance(parsed, dict):
        raise MobileNativeLibsVerificationError(
            f"Manifest {path} must be a JSON object."
        )
    return parsed


def _require_nonempty_str(container: dict[str, Any], key: str, context: str) -> str:
    val = container.get(key)
    if not isinstance(val, str) or not val.strip():
        raise MobileNativeLibsVerificationError(
            f"Manifest field '{key}' must be a non-empty string in {context}."
        )
    return val


def _require_int(container: dict[str, Any], key: str, context: str) -> int:
    val = container.get(key)
    if isinstance(val, bool) or not isinstance(val, int) or val <= 0:
        raise MobileNativeLibsVerificationError(
            f"Manifest field '{key}' must be a positive integer in {context}."
        )
    return val


def _is_within_dir(base_dir: pathlib.Path, candidate: pathlib.Path) -> bool:
    try:
        candidate.resolve(strict=False).relative_to(base_dir.resolve(strict=False))
        return True
    except ValueError:
        return False


def verify_android_manifest(repo_root: pathlib.Path) -> int:
    """Validate android/app/src/main/jniLibs/ against native_libs.manifest.json."""
    android_dir = repo_root / ANDROID_DIR_RELPATH
    manifest_path = repo_root / ANDROID_MANIFEST_RELPATH
    manifest = _load_json_manifest(manifest_path)

    if manifest.get("platform") != "android":
        raise MobileNativeLibsVerificationError(
            f"{ANDROID_MANIFEST_RELPATH} must declare platform='android'."
        )
    libraries = manifest.get("libraries")
    if not isinstance(libraries, list) or not libraries:
        raise MobileNativeLibsVerificationError(
            f"{ANDROID_MANIFEST_RELPATH} must contain a non-empty 'libraries' list."
        )

    expected_so_relpaths: set[str] = set()
    verified_count = 0

    for lib in libraries:
        if not isinstance(lib, dict):
            raise MobileNativeLibsVerificationError(
                f"Invalid library entry in {ANDROID_MANIFEST_RELPATH}."
            )
        lib_name = _require_nonempty_str(lib, "name", ANDROID_MANIFEST_RELPATH)
        _require_nonempty_str(lib, "repository", f"{ANDROID_MANIFEST_RELPATH}:{lib_name}")
        _require_nonempty_str(lib, "releaseTag", f"{ANDROID_MANIFEST_RELPATH}:{lib_name}")
        _require_nonempty_str(lib, "commitSha", f"{ANDROID_MANIFEST_RELPATH}:{lib_name}")
        abis = lib.get("abis")
        if not isinstance(abis, list) or not abis:
            raise MobileNativeLibsVerificationError(
                f"Library '{lib_name}' must declare at least one ABI entry."
            )

        for abi_entry in abis:
            if not isinstance(abi_entry, dict):
                raise MobileNativeLibsVerificationError(
                    f"Invalid ABI entry in {ANDROID_MANIFEST_RELPATH}:{lib_name}."
                )
            abi = _require_nonempty_str(
                abi_entry, "abi", f"{ANDROID_MANIFEST_RELPATH}:{lib_name}"
            )
            rel = _require_nonempty_str(
                abi_entry, "path", f"{ANDROID_MANIFEST_RELPATH}:{lib_name}:{abi}"
            )
            expected_sha = _require_nonempty_str(
                abi_entry, "sha256", f"{ANDROID_MANIFEST_RELPATH}:{rel}"
            )
            expected_size = _require_int(
                abi_entry, "sizeBytes", f"{ANDROID_MANIFEST_RELPATH}:{rel}"
            )
            manifest_aligns_raw = abi_entry.get("ptLoadAlignments")
            if not isinstance(manifest_aligns_raw, list) or not manifest_aligns_raw:
                raise MobileNativeLibsVerificationError(
                    f"{ANDROID_MANIFEST_RELPATH}:{rel} must declare non-empty ptLoadAlignments."
                )
            try:
                manifest_aligns = [int(str(x), 0) for x in manifest_aligns_raw]
            except ValueError as exc:
                raise MobileNativeLibsVerificationError(
                    f"Invalid ptLoadAlignments in {ANDROID_MANIFEST_RELPATH}:{rel}: {exc}"
                ) from exc

            full_rel = f"{ANDROID_DIR_RELPATH}/{rel}"
            if full_rel in expected_so_relpaths:
                raise MobileNativeLibsVerificationError(
                    f"Duplicate Android binary path in manifest: {full_rel}"
                )
            expected_so_relpaths.add(full_rel)

            file_path = android_dir / rel
            if not _is_within_dir(android_dir, file_path):
                raise MobileNativeLibsVerificationError(
                    f"Android manifest path escapes {ANDROID_DIR_RELPATH}: {rel}"
                )
            if file_path.is_symlink():
                raise MobileNativeLibsVerificationError(
                    f"Android native library must not be a symlink: {full_rel}"
                )
            if not file_path.is_file():
                raise MobileNativeLibsVerificationError(
                    f"Missing Android native library declared in manifest: {full_rel}"
                )

            actual_size = file_path.stat().st_size
            if actual_size != expected_size:
                raise MobileNativeLibsVerificationError(
                    f"Size mismatch for {full_rel}: manifest={expected_size}, disk={actual_size}"
                )

            actual_sha = sha256_file(file_path)
            if actual_sha != expected_sha:
                raise MobileNativeLibsVerificationError(
                    f"SHA-256 mismatch for {full_rel}: manifest={expected_sha}, disk={actual_sha}"
                )

            actual_aligns = parse_elf_pt_load_alignments(file_path)
            if any(a < MIN_ANDROID_PT_LOAD_ALIGNMENT for a in actual_aligns):
                formatted = [hex(a) for a in actual_aligns]
                raise MobileNativeLibsVerificationError(
                    f"{full_rel} fails 16 KB Android 15+ ELF PT_LOAD alignment "
                    f"(required >= {hex(MIN_ANDROID_PT_LOAD_ALIGNMENT)}, got {formatted})."
                )
            if actual_aligns != manifest_aligns:
                raise MobileNativeLibsVerificationError(
                    f"PT_LOAD alignment mismatch for {full_rel}: "
                    f"manifest={[hex(a) for a in manifest_aligns]}, "
                    f"disk={[hex(a) for a in actual_aligns]}."
                )

            verified_count += 1

    # Detect untracked .so files or unexpected top-level files in jniLibs/
    on_disk_so: set[str] = set()
    for entry in sorted(android_dir.rglob("*")):
        if entry.name == ".DS_Store" or entry.is_dir():
            continue
        if entry.is_symlink():
            raise MobileNativeLibsVerificationError(
                f"Symlink not permitted under {ANDROID_DIR_RELPATH}: {entry}"
            )
        rel_posix = entry.relative_to(repo_root).as_posix()
        if rel_posix == ANDROID_MANIFEST_RELPATH:
            continue
        on_disk_so.add(rel_posix)

    unexpected = sorted(on_disk_so - expected_so_relpaths)
    if unexpected:
        raise MobileNativeLibsVerificationError(
            f"Untracked file(s) in {ANDROID_DIR_RELPATH}/ not listed in "
            f"{ANDROID_MANIFEST_RELPATH}: {', '.join(unexpected)}"
        )

    return verified_count


def verify_ios_manifest(repo_root: pathlib.Path) -> int:
    """Validate ios/LocalPods/zenon_native_libs/ against native_libs.manifest.json."""
    ios_dir = repo_root / IOS_DIR_RELPATH
    manifest_path = repo_root / IOS_MANIFEST_RELPATH
    manifest = _load_json_manifest(manifest_path)

    if manifest.get("platform") != "ios":
        raise MobileNativeLibsVerificationError(
            f"{IOS_MANIFEST_RELPATH} must declare platform='ios'."
        )
    frameworks = manifest.get("frameworks")
    if not isinstance(frameworks, list) or not frameworks:
        raise MobileNativeLibsVerificationError(
            f"{IOS_MANIFEST_RELPATH} must contain a non-empty 'frameworks' list."
        )

    expected_binaries: set[str] = set()
    expected_xcframeworks: set[str] = set()
    verified_count = 0

    for fw in frameworks:
        if not isinstance(fw, dict):
            raise MobileNativeLibsVerificationError(
                f"Invalid framework entry in {IOS_MANIFEST_RELPATH}."
            )
        fw_name = _require_nonempty_str(fw, "name", IOS_MANIFEST_RELPATH)
        xcfw = _require_nonempty_str(fw, "xcframework", f"{IOS_MANIFEST_RELPATH}:{fw_name}")
        _require_nonempty_str(fw, "repository", f"{IOS_MANIFEST_RELPATH}:{fw_name}")
        _require_nonempty_str(fw, "releaseTag", f"{IOS_MANIFEST_RELPATH}:{fw_name}")
        _require_nonempty_str(fw, "commitSha", f"{IOS_MANIFEST_RELPATH}:{fw_name}")
        expected_xcframeworks.add(xcfw)

        slices = fw.get("slices")
        if not isinstance(slices, list) or not slices:
            raise MobileNativeLibsVerificationError(
                f"Framework '{fw_name}' must declare at least one slice."
            )

        for slice_entry in slices:
            if not isinstance(slice_entry, dict):
                raise MobileNativeLibsVerificationError(
                    f"Invalid slice entry in {IOS_MANIFEST_RELPATH}:{fw_name}."
                )
            lib_id = _require_nonempty_str(
                slice_entry, "libraryIdentifier", f"{IOS_MANIFEST_RELPATH}:{fw_name}"
            )
            rel = _require_nonempty_str(
                slice_entry, "binaryPath", f"{IOS_MANIFEST_RELPATH}:{fw_name}:{lib_id}"
            )
            expected_sha = _require_nonempty_str(
                slice_entry, "sha256", f"{IOS_MANIFEST_RELPATH}:{rel}"
            )
            expected_size = _require_int(
                slice_entry, "sizeBytes", f"{IOS_MANIFEST_RELPATH}:{rel}"
            )

            full_rel = f"{IOS_DIR_RELPATH}/{rel}"
            if full_rel in expected_binaries:
                raise MobileNativeLibsVerificationError(
                    f"Duplicate iOS binary path in manifest: {full_rel}"
                )
            expected_binaries.add(full_rel)

            file_path = ios_dir / rel
            if not _is_within_dir(ios_dir, file_path):
                raise MobileNativeLibsVerificationError(
                    f"iOS manifest path escapes {IOS_DIR_RELPATH}: {rel}"
                )
            if file_path.is_symlink():
                raise MobileNativeLibsVerificationError(
                    f"iOS native binary must not be a symlink: {full_rel}"
                )
            if not file_path.is_file():
                raise MobileNativeLibsVerificationError(
                    f"Missing iOS native binary declared in manifest: {full_rel}"
                )

            actual_size = file_path.stat().st_size
            if actual_size != expected_size:
                raise MobileNativeLibsVerificationError(
                    f"Size mismatch for {full_rel}: manifest={expected_size}, disk={actual_size}"
                )

            verify_macho_magic(file_path, full_rel)
            actual_sha = sha256_file(file_path)
            if actual_sha != expected_sha:
                raise MobileNativeLibsVerificationError(
                    f"SHA-256 mismatch for {full_rel}: manifest={expected_sha}, disk={actual_sha}"
                )

            verified_count += 1

    # Detect unexpected top-level entries or untracked Mach-O binaries in zenon_native_libs/
    allowed_top_level = expected_xcframeworks | {
        "native_libs.manifest.json",
        "zenon_native_libs.podspec",
        ".DS_Store",
    }
    for top in sorted(ios_dir.iterdir(), key=lambda p: p.name):
        if top.name not in allowed_top_level:
            raise MobileNativeLibsVerificationError(
                f"Unexpected entry in {IOS_DIR_RELPATH}/: {top.name}"
            )

    for entry in sorted(ios_dir.rglob("*")):
        if entry.is_dir() or entry.name == ".DS_Store":
            continue
        if entry.is_symlink():
            raise MobileNativeLibsVerificationError(
                f"Symlink not permitted under {IOS_DIR_RELPATH}: {entry}"
            )
        rel_posix = entry.relative_to(repo_root).as_posix()
        if rel_posix in expected_binaries:
            continue
        # Ensure no untracked Mach-O binary is hiding anywhere under zenon_native_libs/
        with entry.open("rb") as handle:
            magic = handle.read(4)
        if magic in MACHO_MAGICS:
            raise MobileNativeLibsVerificationError(
                f"Untracked Mach-O binary in {IOS_DIR_RELPATH}/ not listed in "
                f"{IOS_MANIFEST_RELPATH}: {rel_posix}"
            )

    return verified_count


def get_changed_mobile_native_paths(
    repo_root: pathlib.Path,
    *,
    base_ref: str,
    head_ref: str = "HEAD",
) -> list[str]:
    """Return changed paths under Android or iOS native library directories."""
    for label, ref in (("base_ref", base_ref), ("head_ref", head_ref)):
        if not ref or ref.startswith("-"):
            raise MobileNativeLibsVerificationError(
                f"Invalid git ref for {label}: {ref!r}"
            )
    cmd = [
        "git",
        "-C",
        str(repo_root),
        "diff",
        "-z",
        "--name-only",
        "--no-renames",
        "--end-of-options",
        base_ref,
        head_ref,
        "--",
        ANDROID_DIR_RELPATH,
        IOS_DIR_RELPATH,
    ]
    try:
        proc = subprocess.run(cmd, check=False, capture_output=True)
    except OSError as exc:
        raise MobileNativeLibsVerificationError(
            f"Failed invoking git diff: {exc}"
        ) from exc

    if proc.returncode != 0:
        stderr = proc.stderr.decode("utf-8", errors="replace").strip()
        raise MobileNativeLibsVerificationError(
            f"git diff {base_ref}..{head_ref} failed (exit {proc.returncode}): {stderr}"
        )

    raw_entries = proc.stdout.decode("utf-8", errors="surrogateescape").split("\0")
    return [entry for entry in raw_entries if entry]


def verify_pr_diff_updates_manifests(changed_paths: Sequence[str]) -> None:
    """Fail if mobile native binaries change without updating their manifest."""
    normalized = [p.strip("/") for p in changed_paths if p.strip("/")]
    for dir_rel, manifest_rel in (
        (ANDROID_DIR_RELPATH, ANDROID_MANIFEST_RELPATH),
        (IOS_DIR_RELPATH, IOS_MANIFEST_RELPATH),
    ):
        prefix = f"{dir_rel}/"
        area_changes = [p for p in normalized if p == dir_rel or p.startswith(prefix)]
        if not area_changes:
            continue
        non_manifest = [p for p in area_changes if p != manifest_rel]
        if non_manifest and manifest_rel not in area_changes:
            raise MobileNativeLibsVerificationError(
                f"Files under {dir_rel}/ changed ({', '.join(sorted(non_manifest))}) "
                f"without updating {manifest_rel}. Update the provenance manifest "
                "alongside mobile native binary changes."
            )


def verify_mobile_native_libs(
    repo_root: pathlib.Path,
    *,
    base_ref: str | None = None,
    head_ref: str = "HEAD",
    changed_paths: Sequence[str] | None = None,
) -> tuple[int, int]:
    """Run all Android & iOS mobile native library checks."""
    if changed_paths is not None:
        verify_pr_diff_updates_manifests(changed_paths)
    elif base_ref is not None:
        diff_paths = get_changed_mobile_native_paths(
            repo_root, base_ref=base_ref, head_ref=head_ref
        )
        verify_pr_diff_updates_manifests(diff_paths)

    android_count = verify_android_manifest(repo_root)
    ios_count = verify_ios_manifest(repo_root)
    return android_count, ios_count


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=(
            "Verify Android jniLibs and iOS xcframework binaries against their "
            "committed native_libs.manifest.json files."
        )
    )
    parser.add_argument(
        "--repo-root",
        type=pathlib.Path,
        default=pathlib.Path("."),
        help="Path to the syrius repository root.",
    )
    parser.add_argument(
        "--base-ref",
        default=None,
        help="Optional git base commit/ref to enforce manifest co-modification.",
    )
    parser.add_argument(
        "--head-ref",
        default="HEAD",
        help="Git head commit/ref for diff comparison (default: HEAD).",
    )
    args = parser.parse_args(argv)

    try:
        android_count, ios_count = verify_mobile_native_libs(
            args.repo_root,
            base_ref=args.base_ref,
            head_ref=args.head_ref,
        )
    except MobileNativeLibsVerificationError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(
        f"Verified mobile native libraries: {android_count} Android ELF binaries "
        f"(>= 16 KB PT_LOAD aligned) and {ios_count} iOS Mach-O framework slices."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
