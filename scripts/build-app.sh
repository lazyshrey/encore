#!/bin/bash
# Builds build/Encore.app; with --install, moves it to /Applications. Set SIGN_IDENTITY to sign with a certificate; the default is an ad-hoc signature.
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${SIGN_IDENTITY:--}"
app="build/Encore.app"
work="build/work"
rm -rf "$app" "$work"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/AppIcon.iconset"

swift build -c release --product Encore &
app_build=$!

# The virtual audio device shown in Sound settings
driver="$app/Contents/Resources/Encore.driver"
mkdir -p "$driver/Contents/MacOS" "$driver/Contents/Resources"
swift scripts/make-icon.swift Resources/AppIcon-1024.png "$work/AppIcon.iconset"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp "$app/Contents/Resources/AppIcon.icns" "$driver/Contents/Resources/Encore.icns"
clang -bundle -O2 -arch arm64 -mmacosx-version-min=26.0 -framework CoreAudio -framework CoreFoundation -framework Accelerate \
    -o "$driver/Contents/MacOS/Encore" Driver/EncoreDevice.c
sed -e 's/$(EXECUTABLE_NAME)/Encore/' -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/app.encore.buds.driver/' Driver/Info.plist > "$driver/Contents/Info.plist"
codesign --force --sign "$identity" "$driver"
requirement=$(codesign -d -r- "$driver" 2>/dev/null | sed -n 's/^#* *designated => //p')
[ -n "$requirement" ]

cp -R Resources/Icons Resources/Models licenses "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/licenses/Encore-AGPL-3.0.txt"

wait "$app_build"
cp .build/release/Encore "$app/Contents/MacOS/Encore"

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleName</key><string>Encore</string>
	<key>CFBundleDisplayName</key><string>Encore</string>
	<key>CFBundleExecutable</key><string>Encore</string>
	<key>CFBundleIdentifier</key><string>app.encore.buds</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>26.0</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSBluetoothAlwaysUsageDescription</key><string>Encore connects to your earbuds to read their battery, change their settings and stream hi-res audio.</string>
	<key>NSAudioCaptureUsageDescription</key><string>Encore reads the audio you play so it can stream it to your earbuds in hi-res.</string>
	<key>NSMicrophoneUsageDescription</key><string>Encore reads the audio you play from its own audio device so it can stream it to your earbuds in hi-res. It never listens to a microphone.</string>
</dict></plist>
PLIST
plutil -insert EncoreDriverRequirement -string "$requirement" "$app/Contents/Info.plist"

codesign --force --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
rm -rf "$work"

if [ "${1:-}" = "--install" ]; then
    # The running app hands the earbuds back to macOS before it exits
    osascript -e 'if application id "app.encore.buds" is running then tell application id "app.encore.buds" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 30); do pgrep -xq Encore || break; sleep 1; done
    if pgrep -xq Encore; then echo "Encore is still running. Quit it, then run this again." >&2; exit 1; fi
    rm -rf /Applications/Encore.app
    mv "$app" /Applications/
    echo "Installed /Applications/Encore.app"
else
    echo "Built $PWD/$app"
fi
