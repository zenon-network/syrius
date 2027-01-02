#!/usr/bin/env bash
# Package a built macOS app into the release DMG.
# Usage: package_macos_dmg.sh <app bundle> <output.dmg>
set -euo pipefail

app="$1"
output="$2"
app_name="$(basename "${app}")"

create-dmg --volname syrius \
  --volicon macos/dmg/volume.icns \
  --icon "${app_name}" 210 175 \
  --icon-size 90 \
  --app-drop-link 390 175 \
  --text-size 14 \
  --background macos/dmg/background.png \
  --window-pos 300 200 \
  --window-size 600 325 \
  --hide-extension "${app_name}" \
  --format ULFO \
  --hdiutil-verbose \
  "${output}" "${app}"
