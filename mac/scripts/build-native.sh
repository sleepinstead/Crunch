#!/bin/sh
# Build the native Crunch app: target/native/Crunch.app and target/native/Crunch.dmg.
#
#   scripts/build-native.sh            version from package.json
#   CRUNCH_VERSION=1.1.1 scripts/…     another version (mock builds for testing updates)
#   CRUNCH_BUNDLE_ID=com.crunch.canvas.test   a test copy that runs beside the installed Crunch
#   CRUNCH_APP_ONLY=1                  just the app, no DMG (quick test builds)
#
# Parts: the Rust core as a static library (ffi/) and the app itself (native/: AppKit and
# SwiftUI, no web view). The app is ad-hoc signed as a whole bundle (no Developer ID yet), so a
# downloaded copy opens with "Open Anyway" instead of being reported as damaged.
set -e
cd "$(dirname "$0")/.."
version=${CRUNCH_VERSION:-$(node -p "require('./package.json').version")}
out=target/native
app=$out/Crunch.app
export MACOSX_DEPLOYMENT_TARGET=13.0

echo "Building Crunch $version"
cargo build --release -p crunch-ffi
swift build -c release --package-path native

rm -rf "$out" && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "native/.build/release/Crunch" "$app/Contents/MacOS/crunch"
sed -e "s/__VERSION__/$version/g" -e "s/__BUNDLE_ID__/${CRUNCH_BUNDLE_ID:-com.crunch.canvas}/g" native/Info.plist > "$app/Contents/Info.plist"
# The icon and the app's font (Plus Jakarta Sans, SIL Open Font License: fonts/OFL.txt).
cp native/Resources/icon.icns "$app/Contents/Resources/icon.icns"
cp -R native/Resources/fonts "$app/Contents/Resources/fonts"
cp -R native/Resources/onboarding "$app/Contents/Resources/onboarding"
cp -R native/Resources/doodles "$app/Contents/Resources/doodles"
# Crunch's own licence and the licences of what it ships (Settings › General › Legal).
python3 scripts/notices.py
cp native/Resources/notices.txt "$app/Contents/Resources/notices.txt"
cp ../LICENSE "$app/Contents/Resources/LICENSE.txt"
printf 'APPL????' > "$app/Contents/PkgInfo"
codesign --force --sign - --options runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"

if [ -n "$CRUNCH_APP_ONLY" ]; then echo "Built $app"; exit 0; fi

# The installer: a small window, Crunch beside an Applications shortcut (dmg/background.svg).
dmgsrc=$out/dmg-src
mkdir -p "$dmgsrc" && cp -R "$app" "$dmgsrc/"
dmg/bundle_dmg.sh --volname Crunch --volicon native/Resources/icon.icns \
  --background dmg/background.tiff --window-size 600 360 --icon-size 112 \
  --icon Crunch.app 160 150 --hide-extension Crunch.app --app-drop-link 440 150 \
  "$out/Crunch.dmg" "$dmgsrc" >/dev/null
# Every DMG must open on the brand background: the Finder step writes .DS_Store, so check for it.
m=$(hdiutil attach -nobrowse -readonly "$out/Crunch.dmg" | tail -1 | awk -F"\t" "{print \$NF}")
ok=0; [ -f "$m/.DS_Store" ] && [ -f "$m/.background/background.tiff" ] && ok=1
hdiutil detach -quiet "$m"
[ $ok = 1 ] || { echo "Crunch.dmg has no background layout (Finder step failed; allow Automation for Finder)" >&2; exit 1; }
rm -rf "$dmgsrc"
echo "Built $app and $out/Crunch.dmg"
