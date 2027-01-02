#!/usr/bin/env python3
"""Sign a macOS app bundle inside-out with the hardened runtime.

Signing rewrites ``libznn.dylib``, and the app refuses to load a copy whose
SHA-256 differs from its bundled manifest. This script therefore checks the
library against the upstream hash first, signs it, and then records the signed
hash in the bundled manifest before sealing the rest of the app.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
from typing import Callable, Sequence

ADHOC_IDENTITY = "-"
LIBZNN_BLOB_KEY = "lib/embedded_node/blobs/libznn.dylib"
LIBZNN_RELPATH = "Contents/Resources/libznn.dylib"
MANIFEST_RELPATH = (
    "Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/"
    "lib/embedded_node/blobs/libznn.manifest.json"
)
MACHO_MAGICS = {
    bytes.fromhex(magic)
    for magic in (
        "feedface",
        "feedfacf",
        "cefaedfe",
        "cffaedfe",
        "cafebabe",
        "cafebabf",
    )
}
BUNDLE_SUFFIXES = (".framework", ".app", ".xpc", ".appex", ".bundle")

Runner = Callable[[Sequence[str]], str]


class SigningError(RuntimeError):
    """Raised when the app cannot be signed or fails verification."""


def run_command(args: Sequence[str]) -> str:
    """Run a command and return its combined output."""
    proc = subprocess.run(
        list(args),
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    if proc.returncode != 0:
        raise SigningError(
            f"{args[0]} failed (exit {proc.returncode}): {proc.stdout.strip()}"
        )
    return proc.stdout


def sha256_file(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def is_macho(path: pathlib.Path) -> bool:
    with path.open("rb") as handle:
        return handle.read(4) in MACHO_MAGICS


def reject_outside_links(app: pathlib.Path) -> None:
    """Fail if any link leads out of the app, where signing could follow it."""
    if app.is_symlink():
        raise SigningError(f"The app is a link, not a bundle: {app}")
    root = app.resolve()
    for directory, directory_names, file_names in os.walk(root):
        for name in (*directory_names, *file_names):
            path = pathlib.Path(directory) / name
            if path.is_symlink() and not path.resolve().is_relative_to(root):
                raise SigningError(f"Link leads outside the app: {path}")


def find_nested_code(app: pathlib.Path) -> list[pathlib.Path]:
    """Return every nested item to sign, deepest first, excluding the app."""
    targets: set[pathlib.Path] = set()
    for directory, _, file_names in os.walk(app):
        for file_name in file_names:
            path = pathlib.Path(directory) / file_name
            if path.is_symlink() or not is_macho(path):
                continue
            bundle = next(
                (
                    parent
                    for parent in path.parents
                    if parent.suffix in BUNDLE_SUFFIXES
                ),
                app,
            )
            if bundle == app:
                if path.parent != app / "Contents" / "MacOS":
                    targets.add(path)
                continue
            # Bundles are signed as a whole. Loose libraries inside them are
            # signed on their own first.
            if path.suffix == ".dylib":
                targets.add(path)
            while bundle != app:
                targets.add(bundle)
                bundle = next(
                    parent
                    for parent in bundle.parents
                    if parent == app or parent.suffix in BUNDLE_SUFFIXES
                )
    return sorted(targets, key=lambda item: (-len(item.parts), str(item)))


def read_manifest(app: pathlib.Path) -> dict:
    path = app / MANIFEST_RELPATH
    if not path.is_file():
        raise SigningError(f"Bundled libznn manifest not found: {path}")
    return json.loads(path.read_text(encoding="utf-8"))


def verify_upstream_libznn(app: pathlib.Path) -> None:
    """Fail unless the unsigned library is the one named by the manifest."""
    expected = read_manifest(app)["blobs"][LIBZNN_BLOB_KEY]["extracted_sha256"]
    actual = sha256_file(app / LIBZNN_RELPATH)
    if actual != expected:
        raise SigningError(
            f"libznn.dylib does not match its manifest before signing: "
            f"expected {expected}, got {actual}"
        )


def record_signed_libznn(app: pathlib.Path) -> str:
    """Store the signed library's hash, keeping the upstream one alongside."""
    manifest = read_manifest(app)
    blob = manifest["blobs"][LIBZNN_BLOB_KEY]
    signed = sha256_file(app / LIBZNN_RELPATH)
    blob["upstream_extracted_sha256"] = blob["extracted_sha256"]
    blob["extracted_sha256"] = signed
    (app / MANIFEST_RELPATH).write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    return signed


def codesign_args(
    path: pathlib.Path,
    *,
    identity: str,
    entitlements: pathlib.Path | None = None,
) -> list[str]:
    args = [
        "codesign",
        "--force",
        "--options",
        "runtime",
        "--timestamp=none" if identity == ADHOC_IDENTITY else "--timestamp",
        "--sign",
        identity,
    ]
    if entitlements is not None:
        args += ["--entitlements", str(entitlements)]
    return [*args, str(path)]


def verify_signature(
    path: pathlib.Path, *, team_id: str | None, run: Runner = run_command
) -> None:
    """Check the hardened runtime, timestamp and team of one signed item."""
    details = run(["codesign", "--display", "--verbose=4", str(path)])
    flags = re.search(r"flags=0x[0-9a-f]+\(([^)]*)\)", details)
    if flags is None or "runtime" not in flags.group(1).split(","):
        raise SigningError(f"Hardened runtime is not enabled: {path}")
    if team_id is None:
        return
    if f"TeamIdentifier={team_id}\n" not in details:
        raise SigningError(f"Not signed by team {team_id}: {path}")
    if "Authority=Developer ID Application:" not in details:
        raise SigningError(f"Not signed with a Developer ID certificate: {path}")
    if "Timestamp=" not in details:
        raise SigningError(f"Signature has no secure timestamp: {path}")


def sign_app(
    app: pathlib.Path,
    *,
    identity: str,
    entitlements: pathlib.Path,
    team_id: str | None,
    run: Runner = run_command,
) -> None:
    if identity != ADHOC_IDENTITY and team_id is None:
        raise SigningError("--team-id is required with a real identity")
    reject_outside_links(app)
    app = app.resolve()
    verify_upstream_libznn(app)

    libznn = app / LIBZNN_RELPATH
    nested = find_nested_code(app)
    if libznn not in nested:
        raise SigningError("libznn.dylib was not found among the nested code")

    # The manifest lives inside App.framework, so record the signed hash before
    # that framework is sealed.
    run(codesign_args(libznn, identity=identity))
    print(f"Recorded signed libznn.dylib hash {record_signed_libznn(app)}")

    for path in nested:
        if path != libznn:
            run(codesign_args(path, identity=identity))
    run(codesign_args(app, identity=identity, entitlements=entitlements))

    run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app)])
    for path in [*nested, app]:
        verify_signature(path, team_id=team_id, run=run)
    print(f"Signed and verified {len(nested) + 1} items in {app.name}")


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=pathlib.Path)
    parser.add_argument(
        "--identity",
        required=True,
        help="Developer ID Application identity, or '-' for a local test.",
    )
    parser.add_argument("--entitlements", type=pathlib.Path, required=True)
    parser.add_argument("--team-id", default=None)
    return parser.parse_args(argv)


def main(argv: Sequence[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        sign_app(
            args.app,
            identity=args.identity,
            entitlements=args.entitlements,
            team_id=args.team_id or None,
        )
    except (SigningError, OSError, KeyError, ValueError) as exc:
        print(f"::error::{exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
