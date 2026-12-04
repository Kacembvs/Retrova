#!/usr/bin/env bash
# Construit DolphinKit.framework : le moteur GameCube / Wii de DolphiniOS (Dolphin pour iPhone) avec
# l'hôte Rétrova (gckit/), sans l'interface de l'app DolphiniOS, + ses données (Sys) et le shader CRT.
set -euo pipefail

DOLPHIN_SHA="7cac54161659421ed95c2cd1c0b0746539a4cd38"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/dolphin-src"
BUILD="$SRC/build-retrova"
OUT="$ROOT/Vendor/DolphinKit.framework"
LOG="$ROOT/build/dolphin-kit.log"

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin https://github.com/OatmealDome/dolphin-ios.git
fi
git -C "$SRC" fetch -q --depth 1 origin "$DOLPHIN_SHA"
git -C "$SRC" checkout -q -f FETCH_HEAD
git -C "$SRC" submodule update --init --recursive --depth 1 --jobs 8 \
  || git -C "$SRC" submodule update --init --recursive --jobs 8

echo "== Adaptation pour Rétrova"
python3 "$ROOT/scripts/patch_dolphin_kit.py" "$SRC" "$ROOT/gckit"

echo "== Configuration (iphoneos, Release)"
if [ ! -f "$BUILD/build.ninja" ]; then
  cmake -S "$SRC" -B "$BUILD" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$SRC/Externals/ios-cmake/ios.toolchain.cmake" \
    -DPLATFORM=OS64 -DDEPLOYMENT_TARGET=16.0 \
    -DENABLE_VISIBILITY=ON -DENABLE_BITCODE=OFF -DENABLE_ARC=ON \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_FLAGS="-fPIC" \
    -DIOS=ON -DENABLE_ANALYTICS=NO -DUSE_SYSTEM_LIBS=OFF -DENABLE_TESTS=OFF \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 2>&1 | tail -n 40
fi

echo "== Compilation"
if ! ninja -C "$BUILD" dolphin > "$LOG" 2>&1; then
  echo "== Échec de compilation, erreurs :" >&2
  grep -E -B2 -A6 "error:|fatal error|Undefined symbols|ld: " "$LOG" | head -n 400 >&2
  tail -n 60 "$LOG" >&2
  exit 1
fi
tail -n 3 "$LOG"

DYLIB="$(find "$BUILD" -name 'libdolphin.dylib' -type f | head -n 1)"
[ -n "$DYLIB" ] || { echo "libdolphin.dylib introuvable" >&2; exit 1; }

echo "== DolphinKit.framework"
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$DYLIB" "$OUT/DolphinKit"
install_name_tool -id "@rpath/DolphinKit.framework/DolphinKit" "$OUT/DolphinKit"
cat > "$OUT/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>DolphinKit</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.dolphin</string>
  <key>CFBundleName</key><string>DolphinKit</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>16.0</string>
</dict>
</plist>
PLIST
cp -R "$SRC/Data/Sys" "$OUT/Sys"
cp "$ROOT/gckit/retrova_crt.glsl" "$OUT/Sys/Shaders/retrova_crt.glsl"

echo "Dépendances :"; otool -L "$OUT/DolphinKit" | head -n 40
du -sh "$OUT" "$OUT/DolphinKit" "$OUT/Sys"
nm -gU "$OUT/DolphinKit" | grep retrova_gc || { echo "fonctions retrova_gc_* absentes" >&2; exit 1; }
echo "== OK"
