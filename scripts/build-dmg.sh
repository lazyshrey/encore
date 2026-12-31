#!/bin/bash
# Builds Encore and packs it into build/Encore-<version>.dmg. SIGN_IDENTITY works as in build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/Encore.app"
work="build/dmg"

scripts/build-app.sh
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
dmg="build/Encore-$version.dmg"
rm -rf "$work" "$dmg"
mkdir -p "$work"

# dmgbuild writes the window's layout without needing Finder. It stays inside build/
python3 -m venv "$work/env"
"$work/env/bin/pip" install --quiet --disable-pip-version-check dmgbuild==2.0.0
swift scripts/make-dmg-background.swift Resources/Installer/art.png "$work/background.tiff"
"$work/env/bin/dmgbuild" -s scripts/dmg-settings.py -D app="$app" -D icon="$app/Contents/Resources/AppIcon.icns" \
    -D background="$work/background.tiff" Encore "$dmg" >/dev/null

if [ -n "${SIGN_IDENTITY:-}" ]; then codesign --sign "$SIGN_IDENTITY" "$dmg"; fi

# What people get has to be intact: a changed app would be reported as damaged
mount="$work/mount"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$dmg"
codesign --verify --strict --deep "$mount/Encore.app" || { hdiutil detach -quiet "$mount"; rm -f "$dmg"; exit 1; }
hdiutil detach -quiet "$mount"
rm -rf "$work"
echo "Built $PWD/$dmg"
shasum -a 256 "$dmg"
