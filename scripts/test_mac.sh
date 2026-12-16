#!/usr/bin/env bash
# Renders every sample and test file with the built app, and checks each one gives a picture.
# Extra files or folders to try can be passed as arguments: bash scripts/test_mac.sh ~/Models
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/mac/build/Peek3D.app/Contents/MacOS/Peek3D"
OUT="$(mktemp -d)"
[ -x "$BIN" ] || { echo "Build first: bash scripts/build_mac.sh"; exit 1; }

failed=0
check() {  # check <file> <expected exit code>
  local name; name="$(basename "$1")"
  "$BIN" --render "$1" "$OUT/$name.png" 128 >/dev/null 2>"$OUT/err"
  local code=$?
  if [ "$code" -eq "$2" ] && { [ "$2" -ne 0 ] || [ -s "$OUT/$name.png" ]; }; then
    echo "ok    $name"
  else
    echo "FAIL  $name (exit $code) $(cat "$OUT/err")"; failed=1
  fi
}

for f in "$ROOT"/samples/* "$ROOT"/tests/fixtures/*.blend; do
  case "$(basename "$f")" in no-thumbnail.blend) check "$f" 2 ;; *) check "$f" 0 ;; esac
done
for extra in "$@"; do
  find "$extra" -type f \( -iname '*.blend' -o -iname '*.fbx' -o -iname '*.glb' -o -iname '*.gltf' \
    -o -iname '*.obj' -o -iname '*.stl' -o -iname '*.ply' \) | while read -r f; do check "$f" 0; done
done
echo "pictures in $OUT"
exit $failed
