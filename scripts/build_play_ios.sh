#!/usr/bin/env bash
# Construit le cœur PS2 Play! (libretro, OpenGL ES) pour iOS arm64 et l'emballe en Vendor/Play.framework.
# Patch Rétrova : mémoire JIT préparée par StikDebug (iOS 26+, TXM), écrite via un mappage RW.
set -euo pipefail

PLAY_SHA="1f27232772e484bfb79364b751b84f41f4c87481"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/build/play-src"
OUT="$ROOT/Vendor/Play.framework"

if [ ! -d "$WORK/.git" ]; then
  mkdir -p "$WORK"
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin https://github.com/jpd002/Play-.git
fi
git -C "$WORK" fetch -q --depth 1 origin "$PLAY_SHA"
git -C "$WORK" checkout -q -f FETCH_HEAD
git -C "$WORK" submodule update --init --recursive --depth 1 || git -C "$WORK" submodule update --init --recursive

echo "== Patchs Rétrova (JIT iOS 26+)"
git -C "$WORK/deps/CodeGen" checkout -q -- .
git -C "$WORK" checkout -q -- Source
git -C "$WORK/deps/CodeGen" apply "$ROOT/patches/play/codegen-ios-jit.patch"
git -C "$WORK" apply "$ROOT/patches/play/play-ios-jit.patch"

echo "== Configuration CMake (iOS)"
rm -rf "$WORK/build-ios"
cmake -S "$WORK" -B "$WORK/build-ios" -G Xcode \
  -DCMAKE_TOOLCHAIN_FILE="$WORK/deps/Dependencies/cmake-ios/ios.cmake" -DTARGET_IOS=ON \
  -DBUILD_PLAY=OFF -DBUILD_TESTS=OFF -DBUILD_PSFPLAYER=OFF -DBUILD_LIBRETRO_CORE=yes \
  -DCMAKE_CXX_FLAGS="-DLOGGING_ENABLED=1" 2>&1 | tail -n 25

echo "== Compilation play_libretro"
LOG="$WORK/build-ios.log"
if ! cmake --build "$WORK/build-ios" --config Release --target play_libretro -- \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO -quiet > "$LOG" 2>&1; then
  grep -E "error" "$LOG" | head -n 60 || true
  tail -n 80 "$LOG"
  exit 1
fi
tail -n 5 "$LOG"

DYLIB="$(find "$WORK/build-ios" -name 'play_libretro_ios.dylib' -path '*Release-iphoneos*' | head -n 1)"
[ -n "$DYLIB" ] || { echo "play_libretro_ios.dylib introuvable" >&2; exit 1; }

rm -rf "$OUT"; mkdir -p "$OUT"
cp "$DYLIB" "$OUT/Play"
install_name_tool -id @rpath/Play.framework/Play "$OUT/Play"
otool -L "$OUT/Play" | head -n 20
cat > "$OUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Play</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.core.play</string>
  <key>CFBundleName</key><string>Play</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>16.0</string>
</dict>
</plist>
PLIST
echo "== OK : $OUT"
