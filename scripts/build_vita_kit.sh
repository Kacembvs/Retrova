#!/usr/bin/env bash
# Construit Vita3KKit.framework : le moteur PS Vita de Hinoki (basé sur Vita3K, GPL-2.0), sans l'interface de son app
# ni ses moteurs 3DS et Switch, prêt à être chargé par Rétrova (dlopen). L'hôte (vitakit/) expose retrova_vita_*.
set -euo pipefail

HINOKI_SHA="32abb43ec5cc14ab96c86dc8c7739b09b8ac4fbd"
VCPKG_TAG="77df67cfff9c12ccfdb52284e07c87c75092f723"   # builtin-baseline de vcpkg.json
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/hinoki-src"
B="$ROOT/build/hinoki-build"
OUT="$ROOT/Vendor/Vita3KKit.framework"
LOG="$ROOT/build/vita-kit.log"
JOBS="$(sysctl -n hw.logicalcpu)"
mkdir -p "$ROOT/build"; : > "$LOG"

run() {  # commande longue : journal complet dans un fichier, erreurs utiles à l'écran
  echo "== $*"
  if ! "$@" >> "$LOG" 2>&1; then
    echo "== Échec, erreurs :" >&2
    grep -E -A8 "error:|fatal error|Undefined symbols|ld: |CMake Error" "$LOG" | tail -n 250 >&2 || true
    tail -n 60 "$LOG" >&2
    exit 1
  fi
}

echo "== Sources"
if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin https://github.com/oledz-i/Vita3KiOS.git
fi
git -C "$SRC" fetch -q --depth 1 origin "$HINOKI_SHA"
git -C "$SRC" checkout -q -f FETCH_HEAD
run git -C "$SRC" -c submodule.fetchJobs=8 submodule update --init --recursive --depth 1
python3 "$ROOT/scripts/patch_vita_kit.py" "$SRC"

export VCPKG_ROOT="$ROOT/build/vcpkg"
export VCPKG_DEFAULT_BINARY_CACHE="$ROOT/build/vcpkg-cache"
mkdir -p "$VCPKG_DEFAULT_BINARY_CACHE"
if [ ! -x "$VCPKG_ROOT/vcpkg" ]; then
  rm -rf "$VCPKG_ROOT"
  run git clone https://github.com/microsoft/vcpkg "$VCPKG_ROOT"
  git -C "$VCPKG_ROOT" checkout -q "$VCPKG_TAG"
  run "$VCPKG_ROOT/bootstrap-vcpkg.sh" -disableMetrics
fi

echo "== Configuration"
LAUNCH=()
command -v ccache >/dev/null && LAUNCH=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache -DCMAKE_OBJC_COMPILER_LAUNCHER=ccache)
run cmake -S "$SRC" -B "$B" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_SYSTEM_PROCESSOR=arm64 \
  -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake" -DVCPKG_TARGET_TRIPLET=arm64-ios \
  -DVCPKG_OVERLAY_TRIPLETS="$SRC/.ci/vcpkg-triplets" -DUSE_LTO=NEVER -DCMAKE_DISABLE_PRECOMPILE_HEADERS=ON \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DRETROVA_VITAKIT="$ROOT/vitakit" "${LAUNCH[@]}"

echo "== Moteur"
# Code de Rétrova d'abord : une erreur se voit en quelques minutes
for f in RetrovaVitaPlatform.mm RetrovaVitaHost.cpp; do
  object="$(ninja -C "$B" -t targets all | grep -oE "^[^:]*${f}\.o" | head -1)"
  [ -n "$object" ] || { echo "objet de $f introuvable" >&2; exit 1; }
  run ninja -C "$B" "$object"
done
# -k 0 : continuer malgré une erreur, pour les voir toutes en un seul essai
run ninja -C "$B" -k 0 -j "$JOBS" vita3k

echo "== Framework"
LIB="$(find "$B" -name 'libVita3K.dylib' -type f | head -1)"
[ -n "$LIB" ] || { echo "libVita3K.dylib introuvable" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$LIB" "$OUT/Vita3KKit"
install_name_tool -id @rpath/Vita3KKit.framework/Vita3KKit "$OUT/Vita3KKit"
xcrun strip -x "$OUT/Vita3KKit"
cp -R "$SRC/vita3k/shaders-builtin" "$OUT/"
rm -rf "$OUT/shaders-builtin/opengl"
cp -R "$SRC/vita3k/icons" "$OUT/icons"
cp "$SRC/dist/game-fixes.txt" "$OUT/"
cp "$SRC/COPYING.txt" "$OUT/LICENSE-Hinoki.txt" 2>/dev/null || cp "$SRC/LICENSE" "$OUT/LICENSE-Hinoki.txt"
cat > "$OUT/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>Vita3KKit</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.vita3kkit</string>
  <key>CFBundleName</key><string>Vita3KKit</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>3.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>15.0</string>
</dict>
</plist>
PL
du -sh "$OUT"
otool -L "$OUT/Vita3KKit"
nm -gU "$OUT/Vita3KKit" | grep -c retrova_vita_ | grep -qx 19 || { nm -gU "$OUT/Vita3KKit"; echo "fonctions retrova_vita_* : nombre inattendu" >&2; exit 1; }
echo "== OK"
