#!/usr/bin/env bash
# Construit le cœur PS1 PCSX ReARMed (libretro) pour iOS arm64, sans recompilateur (pas de JIT),
# et l'emballe en Vendor/PCSXReARMed.framework.
set -euo pipefail

PCSX_SHA="921faa093e588c892d702b96419af2196f3d08dc"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/build/pcsx-src"
OUT="$ROOT/Vendor/PCSXReARMed.framework"

if [ ! -d "$WORK/.git" ]; then
  mkdir -p "$WORK"
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin https://github.com/libretro/pcsx_rearmed.git
fi
git -C "$WORK" fetch -q --depth 1 origin "$PCSX_SHA"
git -C "$WORK" checkout -q -f FETCH_HEAD
git -C "$WORK" submodule update --init --recursive --depth 1 || true

# Correctif Rétrova : sur iOS, retro_miscellaneous.h inclut <sys/param.h> (MAXPATHLEN = 1024) dans
# frontend/libretro.c seulement, alors que le reste du cœur prend MAXPATHLEN = 256 (include/config.h).
# La structure Config n'avait donc pas la même forme des deux côtés : le BIOS choisi était écrit au
# mauvais endroit et le cœur démarrait toujours en BIOS HLE (pas de logo PlayStation).
git -C "$WORK" checkout -q -- include/config.h
perl -0pi -e 's/#ifndef MAXPATHLEN/#include <sys\/param.h>\n#ifndef MAXPATHLEN/' "$WORK/include/config.h"
grep -q "sys/param.h" "$WORK/include/config.h"

echo "== Compilation PCSX ReARMed (ios-arm64, interpréteur)"
make -C "$WORK" -f Makefile.libretro platform=ios-arm64 DYNAREC=0 IOSSDK="$(xcrun -sdk iphoneos --show-sdk-path)" -j"$(sysctl -n hw.ncpu 2>/dev/null || nproc)" 2>&1 | tail -n 40

DYLIB="$(find "$WORK" -maxdepth 1 -name 'pcsx_rearmed_libretro*.dylib' | head -n 1)"
[ -n "$DYLIB" ] || { echo "dylib introuvable" >&2; exit 1; }

rm -rf "$OUT"; mkdir -p "$OUT"
cp "$DYLIB" "$OUT/PCSXReARMed"
install_name_tool -id @rpath/PCSXReARMed.framework/PCSXReARMed "$OUT/PCSXReARMed"
cat > "$OUT/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>PCSXReARMed</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.pcsx</string>
  <key>CFBundleName</key><string>PCSXReARMed</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>16.0</string>
</dict>
</plist>
PLIST
echo "== OK : $OUT"
