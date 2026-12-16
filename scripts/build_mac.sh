#!/usr/bin/env bash
# Builds Peek3D.app (the app and its two Quick Look extensions) with swiftc: no Xcode needed.
#   bash scripts/build_mac.sh            -> mac/build/Peek3D.app
#   bash scripts/build_mac.sh --install  -> also copies it to /Applications and registers the extensions
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAC="$ROOT/mac"
BUILD="$MAC/build"
APP="$BUILD/Peek3D.app"
VERSION="$(cat "$ROOT/VERSION")"
BUILD_NUMBER="$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"
MIN_OS=13.0
ARCHS=(arm64 x86_64)

rm -rf "$BUILD"
mkdir -p "$BUILD/obj"

# The vendored zstd decoder, for zstd-compressed .blend files,
# ufbx and its small bridge, for .fbx files.
for arch in "${ARCHS[@]}"; do
  clang -c -O2 -target "$arch-apple-macos$MIN_OS" "$MAC/Vendor/zstd/zstddeclib.c" -o "$BUILD/obj/zstd-$arch.o"
  clang -c -O2 -target "$arch-apple-macos$MIN_OS" "$MAC/Vendor/ufbx/ufbx.c" -o "$BUILD/obj/ufbx-$arch.o"
  clang -c -O2 -target "$arch-apple-macos$MIN_OS" "$MAC/Vendor/fbx/peek3d_fbx.c" -o "$BUILD/obj/fbx-$arch.o"
done

CORE=("$MAC"/Sources/Core/*.swift)

# build <name> <extra swiftc flags...>: one universal executable from Core + Sources/<name>.
build() {
  local name="$1"; shift
  local outs=()
  for arch in "${ARCHS[@]}"; do
    swiftc -O -whole-module-optimization -parse-as-library -swift-version 5 \
      -target "$arch-apple-macos$MIN_OS" -module-name "Peek3D$name" \
      -import-objc-header "$MAC/Vendor/bridge.h" \
      "${CORE[@]}" "$MAC/Sources/$name"/*.swift \
      "$BUILD/obj/zstd-$arch.o" "$BUILD/obj/ufbx-$arch.o" "$BUILD/obj/fbx-$arch.o" \
      -framework AppKit -framework SceneKit -framework ModelIO -framework Metal \
      -framework QuickLookThumbnailing -framework Quartz \
      "$@" -o "$BUILD/obj/$name-$arch"
    outs+=("$BUILD/obj/$name-$arch")
  done
  lipo -create "${outs[@]}" -output "$BUILD/obj/$name"
}

fill() { sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" "$1" > "$2"; }

echo "Building Peek3D $VERSION ($BUILD_NUMBER)"
build App
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/PlugIns" "$APP/Contents/Resources"
cp "$BUILD/obj/App" "$APP/Contents/MacOS/Peek3D"
fill "$MAC/Info/App.plist" "$APP/Contents/Info.plist"
[ -f "$MAC/Resources/AppIcon.icns" ] && cp "$MAC/Resources/AppIcon.icns" "$APP/Contents/Resources/"

# App extensions start in NSExtensionMain, not in main.
for ext in Thumbnail Preview; do
  build "$ext" -application-extension -Xlinker -e -Xlinker _NSExtensionMain
  appex="$APP/Contents/PlugIns/Peek3D$ext.appex"
  mkdir -p "$appex/Contents/MacOS"
  cp "$BUILD/obj/$ext" "$appex/Contents/MacOS/Peek3D$ext"
  fill "$MAC/Info/$ext.plist" "$appex/Contents/Info.plist"
done

# Sign the extensions first (sandboxed, as macOS requires), then the app.
# Without a "Developer ID Application" identity, sign ad hoc: fine on the Mac that built it.
IDENTITY="${PEEK3D_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
for appex in "$APP"/Contents/PlugIns/*.appex; do
  codesign --force --options runtime --timestamp=none --entitlements "$MAC/Info/Extension.entitlements" \
    --sign "$IDENTITY" "$appex"
done
codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  DEST="/Applications/Peek3D.app"
  pkill -x Peek3D 2>/dev/null || true
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"
  for appex in "$DEST"/Contents/PlugIns/*.appex; do pluginkit -a "$appex"; done
  qlmanage -r >/dev/null 2>&1 || true
  qlmanage -r cache >/dev/null 2>&1 || true
  echo "Installed $DEST"
fi
