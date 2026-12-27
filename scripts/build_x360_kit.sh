#!/usr/bin/env bash
# Construit X360Kit.framework : le moteur Xbox 360 de XeniOS (basé sur Xenia, licence BSD), sans l'interface de son
# app, prêt à être chargé par Rétrova (dlopen). L'hôte (x360kit/) expose des fonctions C retrova_x360_*.
set -euo pipefail

XENIOS_SHA="c746871b762dc5464e6cfdddca658ea945dac78b"   # 2.4.9
PATCHES_SHA=d361717e883226a8db4e6955cecaf9be442dcd6b
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/xenios-src"
B="$ROOT/build/xenios-build"
TOOL="$ROOT/build/xenios-host-tool/xenia-shader-cc"
OUT="$ROOT/Vendor/X360Kit.framework"
LOG="$ROOT/build/x360-kit.log"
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
  git -C "$SRC" remote add origin https://github.com/xenios-jp/XeniOS.git
fi
git -C "$SRC" fetch -q --depth 1 origin "$XENIOS_SHA"
git -C "$SRC" checkout -q -f FETCH_HEAD
MODULES=()
while read -r path; do
  case "$path" in third_party/DirectXShaderCompiler|third_party/mesa|third_party/StikJIT) continue ;; esac
  MODULES+=("$path")
done < <(git -C "$SRC" config -f .gitmodules --get-regexp '\.path$' | cut -d' ' -f2-)
run git -C "$SRC" submodule update --init --depth=1 -j8 -- "${MODULES[@]}"
run git -C "$SRC" submodule update --init --recursive --depth=1 -j8 -- third_party/wxWidgets
# Correctifs par jeu de XeniOS et table de leur assembleur (même commit que xenia-build.py)
PATCHES="$SRC/build/data_repos/game-patches"
if [ ! -f "$PATCHES/patch.py" ]; then
  mkdir -p "$PATCHES"
  git -C "$PATCHES" init -q
  git -C "$PATCHES" fetch -q --depth 1 https://github.com/xenios-jp/game-patches.git "$PATCHES_SHA"
  git -C "$PATCHES" checkout -q -f FETCH_HEAD
fi
python3 "$ROOT/scripts/patch_x360_kit.py" "$SRC" "$ROOT/x360kit"
cd "$SRC"
[ -n "$(ls -d .slang/*/bin/slangc 2>/dev/null)" ] || run ./xenia-build.py slang

LAUNCH=()
command -v ccache >/dev/null && LAUNCH=(-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache
                                        -DCMAKE_OBJC_COMPILER_LAUNCHER=ccache -DCMAKE_OBJCXX_COMPILER_LAUNCHER=ccache)
echo "== Outil des shaders (pour ce Mac)"
if [ ! -x "$TOOL" ]; then
  run cmake -S . -B "$ROOT/build/xenios-host" -G Ninja -DCMAKE_BUILD_TYPE=Release "${LAUNCH[@]}"
  run cmake --build "$ROOT/build/xenios-host" --target xenia-shader-cc
  mkdir -p "$(dirname "$TOOL")"
  cp "$(find "$ROOT/build/xenios-host" -type f -name xenia-shader-cc -perm -u+x -print -quit)" "$TOOL"
fi

echo "== Moteur"
run cmake -S . -B "$B" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
  -DXENIA_BUILD_IOS_TRACE_APP=OFF -DXENIA_ENABLE_GPU_TRACE=OFF -DXENIA_IOS_HOST_SHADER_COMPILER="$TOOL" \
  -DRETROVA_X360KIT="$ROOT/x360kit" "${LAUNCH[@]}"
# -k 0 : continuer malgré une erreur, pour les voir toutes en un seul essai
run ninja -C "$B" -k 0 -j "$JOBS" retrova-x360

echo "== Framework"
LIB="$(find "$B" -name 'libX360Kit.dylib' -type f | head -1)"
[ -n "$LIB" ] || { echo "libX360Kit.dylib introuvable" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$LIB" "$OUT/X360Kit"
install_name_tool -id @rpath/X360Kit.framework/X360Kit "$OUT/X360Kit"
xcrun strip -x "$OUT/X360Kit"
cp LICENSE "$OUT/LICENSE-Xenia.txt"
cat > "$OUT/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>X360Kit</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.x360kit</string>
  <key>CFBundleName</key><string>X360Kit</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>2.4.9</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>26.0</string>
</dict>
</plist>
PL
du -sh "$OUT"
otool -L "$OUT/X360Kit"
nm -gU "$OUT/X360Kit" | grep -c retrova_x360_ | grep -qx 17 || { nm -gU "$OUT/X360Kit"; echo "fonctions retrova_x360_* : nombre inattendu" >&2; exit 1; }
echo "== OK"
