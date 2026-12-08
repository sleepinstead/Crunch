#!/bin/sh
# Rebuild the Mac app icon (native/Resources/icon.icns) from the brand's app icon.
# The source (design/appicon/app-icon.png) fills the whole 1024 px canvas; macOS icons sit on an
# 824 px tile with a 100 px margin, so it is placed on that grid first, then every size is made.
# Needs rsvg-convert (brew install librsvg); sips and iconutil come with macOS.
set -e
cd "$(dirname "$0")/.."
src=../design/appicon/app-icon.png
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# rsvg-convert ignores colour profiles: convert to sRGB first so the colours stay true.
sips --matchTo "/System/Library/ColorSync/Profiles/sRGB Profile.icc" "$src" --out "$tmp/src.png" >/dev/null
b64=$(base64 -i "$tmp/src.png" | tr -d '\n')
printf '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1024" height="1024"><image x="100" y="100" width="824" height="824" xlink:href="data:image/png;base64,%s"/></svg>' "$b64" > "$tmp/grid.svg"
rsvg-convert -w 1024 -h 1024 "$tmp/grid.svg" -o "$tmp/icon.png"
set_=$tmp/icon.iconset
mkdir -p "$set_"
for s in 16 32 128 256 512; do
  sips -z $s $s "$tmp/icon.png" --out "$set_/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$tmp/icon.png" --out "$set_/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set_" -o native/Resources/icon.icns
echo "Icon updated: native/Resources/icon.icns"
