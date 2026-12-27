#!/usr/bin/env bash
# Construit ARMSX3Kit.framework : le moteur PS3 ARMSX3 (RPCS3 pour iPhone, GPL-2.0), sans l'interface de son app,
# prêt à être chargé par Rétrova (dlopen). L'hôte Rétrova (ps3kit/) expose des fonctions C retrova_ps3_*.
# Étapes : build_ps3_kit.sh deps   (LLVM, FFmpeg, MoltenVK — longues, gardées en cache par la CI)
#          build_ps3_kit.sh kit    (cœur + framework)
set -euo pipefail

ARMSX3_SHA="52c1923a378fbd4b51c80368c72d43ae91cb6896"   # ios-0.0.5
LIBRASHADER_SHA="87e8a97b50516d997defeaa168173dcd185d4022"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/armsx3-src"
IOS="$SRC/ios"
OUT="$ROOT/Vendor/ARMSX3Kit.framework"
LOG="$ROOT/build/ps3-kit.log"
STEP="${1:-kit}"
JOBS="$(sysctl -n hw.logicalcpu)"
mkdir -p "$ROOT/build"

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin https://github.com/ARMSX2/ARMSX3.git
fi
git -C "$SRC" fetch -q --depth 1 origin "$ARMSX3_SHA"
git -C "$SRC" checkout -q -f FETCH_HEAD

run() {  # commande longue : journal complet dans un fichier, erreurs utiles à l'écran
  echo "== $*"
  if ! "$@" >> "$LOG" 2>&1; then
    echo "== Échec, erreurs :" >&2
    grep -E -A8 "error:|fatal error|Undefined symbols|ld: |CMake Error" "$LOG" | tail -n 250 >&2 || true
    tail -n 60 "$LOG" >&2
    exit 1
  fi
}

if [ "$STEP" = deps ]; then
  bash "$IOS/scripts/bootstrap-submodules.sh" --with-llvm 3rdparty/llvm/llvm
  LLVM_JOBS="$JOBS" run bash "$IOS/scripts/build-llvm-ios.sh"
  run bash "$IOS/scripts/build-ffmpeg-ios.sh"
  run bash "$IOS/scripts/fetch-moltenvk.sh"
  # Seul ce que le cœur relit est gardé (le cache de GitHub est limité)
  rm -rf "$IOS/build-deps/llvm-ios" "$IOS/build-deps/llvm-host-build" "$IOS/build-deps/llvm-src-patched" \
         "$IOS/build-deps/ffmpeg-src" "$IOS/3rdparty/MoltenVK/macos-pkg" "$IOS/3rdparty/MoltenVK/"*.tar
  du -sh "$IOS/build-deps"/* "$IOS/3rdparty/MoltenVK"
  exit 0
fi

echo "== Sources"
bash "$IOS/scripts/bootstrap-submodules.sh"
# librashader (shaders RetroArch, facultatif) : seuls ses en-têtes sont nécessaires, le moteur le cherche à l'exécution
LS="$IOS/build-deps/librashader-src"
if [ ! -d "$LS/.git" ]; then
  mkdir -p "$LS"; git -C "$LS" init -q
  git -C "$LS" remote add origin https://github.com/SnowflakePowered/librashader.git
fi
git -C "$LS" fetch -q --depth 1 origin "$LIBRASHADER_SHA"
git -C "$LS" checkout -q -f FETCH_HEAD
python3 "$ROOT/scripts/patch_ps3_kit.py" "$SRC"

echo "== Cœur"
LAUNCH=()
command -v ccache >/dev/null && LAUNCH=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
                                        -DCMAKE_OBJC_COMPILER_LAUNCHER=ccache -DCMAKE_OBJCXX_COMPILER_LAUNCHER=ccache)
run bash "$IOS/configure.sh" ios-llvm "${LAUNCH[@]}"
B="$IOS/build/ios-llvm"
# Code de Rétrova d'abord : une erreur se voit en quelques minutes, pas après des heures de cœur
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
CXX="$(xcrun --sdk iphoneos -f clang++)"
MVK="$IOS/3rdparty/MoltenVK/ios-pkg/MoltenVK"
OBJ="$ROOT/build/ps3kit-obj"; rm -rf "$OBJ" "$OUT"; mkdir -p "$OBJ" "$OUT"
FLAGS=(-arch arm64 -isysroot "$SDK" -miphoneos-version-min=17.4 -O2 -std=gnu++20 -fvisibility=hidden
       -I"$SRC" -I"$SRC/rpcs3" -I"$IOS/bridge" -I"$IOS/core" -I"$IOS/core/render" -I"$MVK/include" -I"$B/exports")
run "$CXX" "${FLAGS[@]}" -fobjc-arc -c "$ROOT/ps3kit/RetrovaPS3Host.mm" -o "$OBJ/host.o"
run "$CXX" "${FLAGS[@]}" -c "$IOS/app/Support/frontend_symbols.cpp" -o "$OBJ/frontend.o"
# -k 0 : continuer malgré une erreur, pour les voir toutes en un seul essai
run cmake --build "$B" --target rpcs3_emu armsx3_bridge armsx3_ios_render -- -k 0 -j "$JOBS"
run bash "$IOS/scripts/collect-ios-archives.sh" ios-llvm

echo "== Framework"
echo '_retrova_ps3_*' > "$OBJ/exports.txt"
run "$CXX" -arch arm64 -isysroot "$SDK" -miphoneos-version-min=17.4 -dynamiclib \
  -install_name @rpath/ARMSX3Kit.framework/ARMSX3Kit -Wl,-exported_symbols_list,"$OBJ/exports.txt" \
  -Wl,-dead_strip -Wl,-force_load,"$B/libarmsx3_ios_core.a" \
  "$OBJ/host.o" "$OBJ/frontend.o" "$MVK/static/MoltenVK.xcframework/ios-arm64/libMoltenVK.a" -liconv \
  $(for f in AudioToolbox CoreFoundation CoreMIDI Security Metal QuartzCore IOSurface CoreGraphics Foundation UIKit \
             AVFoundation CoreMedia CoreVideo Accelerate; do printf -- '-framework %s ' "$f"; done) \
  -o "$OUT/ARMSX3Kit"
xcrun strip -x "$OUT/ARMSX3Kit"
# Correctifs de jeux d'ARMSX3 et la liste de ceux que son app met en route (voir apply_game_patches dans l'hôte)
cp "$SRC/android/armsx3-ui/app/src/main/assets/canary_patches.yml" "$OUT/game-patches.yml"
python3 - "$IOS/app/Settings/BundledPatches.swift" "$OUT/game-patches.tsv" <<'PY'
import re, sys
entries = re.findall(r'Entry\(hash: "([^"]+)", name: "([^"]+)", serial: "([^"]+)", appVersion: "([^"]+)"', open(sys.argv[1], encoding="utf-8").read())
if len(entries) < 50: sys.exit("liste des correctifs PS3 illisible")
open(sys.argv[2], "w", encoding="utf-8").write("".join("\t".join(e) + "\n" for e in entries))
print(len(entries), "correctifs de jeux PS3")
PY
mkdir -p "$OUT/Icons"; cp -R "$SRC/bin/Icons/ui" "$OUT/Icons/"
cp "$SRC/LICENSE" "$OUT/LICENSE-ARMSX3.txt"
cat > "$OUT/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>ARMSX3Kit</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.armsx3kit</string>
  <key>CFBundleName</key><string>ARMSX3Kit</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>0.0.5</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>17.4</string>
</dict>
</plist>
PL
du -sh "$OUT"
otool -L "$OUT/ARMSX3Kit"
nm -gU "$OUT/ARMSX3Kit" | grep -c retrova_ps3_ | grep -qx 19 || { nm -gU "$OUT/ARMSX3Kit"; echo "fonctions retrova_ps3_* : nombre inattendu" >&2; exit 1; }
echo "== OK"
