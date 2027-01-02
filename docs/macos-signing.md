# Signing the macOS app

`sign-macos` in `.github/workflows/syrius_builder.yml` signs the app with a
Developer ID certificate, has Apple notarize the DMG, and passes it to the
release. It runs for `v*` tags and manual runs, and only after it is switched
on. Until then, releases contain the unsigned app as before.

## One-time setup

1. The Account Holder of the Apple Developer team creates a **Developer ID
   Application** certificate (issued by **G2**, if asked) and exports it with its
   private key as a password-protected `.p12` file. Keep a backup somewhere
   safe: Apple limits how many of these certificates a team can have, and
   revoking one stops people from installing apps signed with it. New
   certificates last one year.
2. In App Store Connect, create a **team** API key for notarization (the
   Developer role is enough). The `.p8` file can be downloaded only once.
3. In the GitHub repository settings, create an environment named
   `release-signing`. Limit it to `v*` tags, and add a required reviewer if each
   release should be approved by hand.
4. Add these secrets to that environment:

   | Secret | Value |
   |---|---|
   | `APPLE_DEVELOPER_ID_P12_BASE64` | `base64 -i certificate.p12` |
   | `APPLE_DEVELOPER_ID_P12_PASSWORD` | Password of the `.p12` file |
   | `APPLE_CODE_API_KEY` | Full text of the `.p8` file |
   | `APPLE_CODE_API_KEY_ID` | Key ID |
   | `APPLE_CODE_API_ISSUER_ID` | Issuer ID |

5. Add two repository variables: `APPLE_TEAM_ID`, and `MACOS_SIGNING_ENABLED`
   set to `true`.

Once signing is on, a signing or notarization failure stops the release.

## Testing locally

This uses a test signature, which macOS does not accept on other computers:

```sh
flutter build macos --release
python3 .github/scripts/sign_macos_app.py \
  "build/macos/Build/Products/Release/s y r i u s.app" \
  --identity - --entitlements macos/Runner/Release.entitlements
```

## Embedded node library

Signing changes `libznn.dylib`, and the app refuses to load a copy whose hash
differs from its bundled manifest. `sign_macos_app.py` checks the library
against the upstream hash first, then records the signed hash in the bundled
manifest and keeps the original as `upstream_extracted_sha256`.
