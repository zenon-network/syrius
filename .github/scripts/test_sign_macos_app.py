import hashlib
import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))

import sign_macos_app as signer

MACHO = bytes.fromhex("cafebabe")
TEAM = "ABCDE12345"
GOOD_DETAILS = (
    "CodeDirectory v=20500 size=1 flags=0x10000(runtime) hashes=1+7\n"
    "Authority=Developer ID Application: Example (ABCDE12345)\n"
    "Timestamp=1 Jan 2027 at 00:00:00\n"
    "TeamIdentifier=ABCDE12345\n"
)


class FakeCodesign:
    """Records calls and rewrites files the way codesign does."""

    def __init__(self, details=GOOD_DETAILS):
        self.details = details
        self.signed = []
        self.entitled = []
        self.manifest_hash_when_framework_signed = None

    def __call__(self, args):
        path = pathlib.Path(args[-1])
        if "--display" in args:
            return self.details
        if "--sign" in args:
            self.signed.append(path)
            if "--entitlements" in args:
                self.entitled.append(path)
            if path.is_file():
                path.write_bytes(path.read_bytes() + b"signature")
            if path.name == "App.framework":
                app = path.parents[2]
                blob = signer.read_manifest(app)["blobs"][signer.LIBZNN_BLOB_KEY]
                self.manifest_hash_when_framework_signed = blob["extracted_sha256"]
        return ""


class SignMacosAppTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.app = pathlib.Path(temp.name).resolve() / "s y r i u s.app"
        self.entitlements = pathlib.Path(temp.name) / "Release.entitlements"
        self.entitlements.write_text("<plist/>", encoding="utf-8")
        self._write("Contents/MacOS/s y r i u s", MACHO)
        self._write("Contents/Info.plist", b"<plist/>")
        self._write("Contents/Resources/libznn.dylib", MACHO + b"node")
        self._write("Contents/Resources/libpow_links.dylib", MACHO)
        self._write("Contents/Resources/notes.txt", b"text")
        self._write("Contents/Frameworks/App.framework/Versions/A/App", MACHO)
        current = self.app / "Contents/Frameworks/App.framework/Versions/Current"
        current.symlink_to("A")
        self._write(
            signer.MANIFEST_RELPATH,
            json.dumps(
                {
                    "blobs": {
                        signer.LIBZNN_BLOB_KEY: {
                            "extracted_sha256": hashlib.sha256(
                                MACHO + b"node"
                            ).hexdigest()
                        }
                    }
                }
            ).encode(),
        )

    def _write(self, relpath, data):
        path = self.app / relpath
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    def _sign(self, run, **overrides):
        options = {
            "identity": "Developer ID Application: Example (ABCDE12345)",
            "entitlements": self.entitlements,
            "team_id": TEAM,
            "run": run,
        }
        signer.sign_app(self.app, **{**options, **overrides})

    def test_signs_everything_once_and_the_app_last(self):
        run = FakeCodesign()
        self._sign(run)

        self.assertEqual(
            sorted(path.name for path in run.signed),
            ["App.framework", "libpow_links.dylib", "libznn.dylib", "s y r i u s.app"],
        )
        self.assertEqual(run.signed[-1], self.app)
        self.assertEqual(run.entitled, [self.app])

    def test_records_signed_hash_before_sealing_the_manifest(self):
        run = FakeCodesign()
        upstream = signer.sha256_file(self.app / signer.LIBZNN_RELPATH)
        self._sign(run)

        signed = signer.sha256_file(self.app / signer.LIBZNN_RELPATH)
        blob = signer.read_manifest(self.app)["blobs"][signer.LIBZNN_BLOB_KEY]
        self.assertNotEqual(signed, upstream)
        self.assertEqual(blob["extracted_sha256"], signed)
        self.assertEqual(blob["upstream_extracted_sha256"], upstream)
        self.assertEqual(run.manifest_hash_when_framework_signed, signed)

    def test_rejects_a_library_that_does_not_match_the_manifest(self):
        self._write(signer.LIBZNN_RELPATH, MACHO + b"tampered")
        run = FakeCodesign()
        with self.assertRaisesRegex(signer.SigningError, "before signing"):
            self._sign(run)
        self.assertEqual(run.signed, [])

    def test_rejects_links_that_lead_outside_the_app(self):
        outside = self.app.parent / "outside"
        outside.mkdir()
        (outside / "script.py").write_text("trusted", encoding="utf-8")
        link = self.app / "Contents/Resources/link"
        for target in ("../../../outside/script.py", "../../../outside", outside):
            with self.subTest(target=target):
                link.symlink_to(target)
                self.addCleanup(link.unlink, missing_ok=True)
                run = FakeCodesign()
                with self.assertRaisesRegex(signer.SigningError, "outside the app"):
                    self._sign(run)
                self.assertEqual(run.signed, [])
                link.unlink()

    def test_rejects_an_app_that_is_itself_a_link(self):
        real = self.app.with_name("real.app")
        self.app.rename(real)
        self.app.symlink_to(real)
        run = FakeCodesign()
        with self.assertRaisesRegex(signer.SigningError, "is a link"):
            self._sign(run)
        self.assertEqual(run.signed, [])

    def test_rejects_signatures_apple_would_not_notarize(self):
        for missing, message in (
            ("(runtime)", "Hardened runtime"),
            ("TeamIdentifier=ABCDE12345\n", "team"),
            ("Authority=Developer ID Application:", "Developer ID"),
            ("Timestamp=", "timestamp"),
        ):
            with self.subTest(missing=missing):
                with self.assertRaisesRegex(signer.SigningError, message):
                    signer.verify_signature(
                        self.app,
                        team_id=TEAM,
                        run=FakeCodesign(GOOD_DETAILS.replace(missing, "")),
                    )

    def test_requires_a_team_for_a_real_identity(self):
        with self.assertRaisesRegex(signer.SigningError, "team-id"):
            self._sign(FakeCodesign(), team_id=None)


if __name__ == "__main__":
    unittest.main()
