#!/usr/bin/env bash
# Packs the built app into dist/Tumble.dmg (with its blueprint window) and dist/Tumble.zip.
#   bash scripts/build_mac.sh && bash scripts/package_mac.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/mac/build/Tumble.app"
DIST="$ROOT/dist"
STAGING="$DIST/dmg-staging"
[ -d "$APP" ] || { echo "Build first: bash scripts/build_mac.sh"; exit 1; }

rm -rf "$STAGING" "$DIST/Tumble.dmg" "$DIST/Tumble.zip"
mkdir -p "$STAGING/.background"
cp -R "$APP" "$STAGING/Tumble.app"
ln -s /Applications "$STAGING/Applications"
cp "$ROOT/scripts/dmg/background.tiff" "$STAGING/.background/background.tiff"

RW="$DIST/Tumble-rw.dmg"
hdiutil create -volname "Tumble" -srcfolder "$STAGING" -ov -format UDRW -fs HFS+ "$RW" >/dev/null
MOUNT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk -F'\t' '/\/Volumes\// { print $NF; exit }')"
VOLUME="$(basename "$MOUNT")"
# The window that opens with the disk: 640 × 400, Tumble on the left, Applications on the right,
# on the blueprint grid (scripts/dmg/background.tiff, made by scripts/brand/make_brand.swift).
if ! osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLUME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 548}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "Tumble.app" of container window to {170, 215}
    set position of item "Applications" of container window to {470, 215}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
then
  echo "warning: Finder could not lay out the disk window; Tumble.dmg opens as a plain window" >&2
fi
chmod -Rf go-w "$MOUNT" 2>/dev/null || true
sync
hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -ov -o "$DIST/Tumble.dmg" >/dev/null
rm -f "$RW"
rm -rf "$STAGING"
(cd "$ROOT/mac/build" && ditto -c -k --keepParent Tumble.app "$DIST/Tumble.zip")
(cd "$DIST" && shasum -a 256 Tumble.dmg Tumble.zip > checksums.txt)
echo "Packed $DIST/Tumble.dmg and Tumble.zip"
