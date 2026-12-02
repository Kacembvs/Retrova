#!/usr/bin/env bash
# Builds the Flycast libretro core for iOS (arm64) with Retrova's JIT patch,
# and packages it as Vendor/Flycast.framework.
set -euo pipefail

FLYCAST_SHA="ecd369ff8dc5f41c450b88ef11bc0aed091bb064"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/build/flycast-src"
OUT="$ROOT/Vendor/Flycast.framework"

if [ ! -d "$WORK/.git" ]; then
  mkdir -p "$WORK"
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin https://github.com/flyinghead/flycast.git
fi
git -C "$WORK" fetch -q --depth 1 origin "$FLYCAST_SHA"
git -C "$WORK" checkout -q -f FETCH_HEAD
git -C "$WORK" submodule update --init --recursive --depth 1 --jobs 8

echo "== Applying Retrova patches"
for p in "$ROOT"/patches/*.patch; do
  git -C "$WORK" apply --whitespace=nowarn "$p"
  echo "   applied $(basename "$p")"
done

echo "== Configuring"
cmake -S "$WORK" -B "$WORK/build-ios" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
  -DLIBRETRO=ON \
  -DUSE_OPENMP=OFF \
  -DUSE_VULKAN=OFF \
  -DCMAKE_C_FLAGS="-DIOS" \
  -DCMAKE_CXX_FLAGS="-DIOS" \
  -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO

echo "== Building"
cmake --build "$WORK/build-ios" --target flycast_libretro --config Release -- -quiet

DYLIB="$(find "$WORK/build-ios" -name 'flycast_libretro*.dylib' -type f | head -n 1)"
if [ -z "$DYLIB" ]; then
  echo "flycast_libretro.dylib not found" >&2
  exit 1
fi
echo "== Packaging $DYLIB"

rm -rf "$OUT"
mkdir -p "$OUT"
cp "$DYLIB" "$OUT/Flycast"
install_name_tool -id @rpath/Flycast.framework/Flycast "$OUT/Flycast"
cat > "$OUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Flycast</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.flycast</string>
  <key>CFBundleName</key><string>Flycast</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>16.0</string>
</dict>
</plist>
PLIST
echo "== Done: $OUT"
