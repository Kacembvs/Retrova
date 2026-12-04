#!/usr/bin/env bash
# Construit ARMSX2iOS.framework : le cœur PS2 ARMSX2 (PCSX2 pour iPhone) avec sa couche iOS (Bridge/, Runtime/),
# prêt à être chargé par Rétrova (dlopen), sans l'interface SwiftUI ni l'AppDelegate de l'app ARMSX2.
# L'hôte Rétrova (ps2kit/) remplace la préparation faite par l'app et expose des fonctions C retrova_ps2_*.
set -euo pipefail

ARMSX2_SHA="6e660f4a5f9610c1ecbdabcbc5c1c8194224d1a1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/armsx2-src"
IOS="$SRC/platforms/ios"
OUT="$ROOT/Vendor/ARMSX2iOS.framework"
BUILD="$IOS/build/retrova-kit"

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin https://github.com/ARMSX2/ARMSX2.git
fi
git -C "$SRC" fetch -q --depth 1 origin "$ARMSX2_SHA"
git -C "$SRC" checkout -q -f FETCH_HEAD
git -C "$SRC" submodule update --init --recursive --depth 1 --jobs 8

echo "== Adaptation pour Rétrova"
python3 "$ROOT/scripts/patch_armsx2_kit.py" "$IOS"

echo "== Projet Xcode (cible framework)"
cmake -S "$IOS" -B "$BUILD" -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DARMSX2_REAL_DEVICE=ON \
  -DARMSX2_ENABLE_JIT_ENTITLEMENTS=OFF \
  -DARMSX2_BUNDLE_IDENTIFIER=com.kacembvs.retrova.armsx2 \
  -DARMSX2_RETROVA_KIT=ON \
  -DRETROVA_KIT_DIR="$ROOT/ps2kit" 2>&1 | tail -n 30

echo "== Compilation (le cœur est construit d'abord par le script d'ARMSX2)"
LOG="$ROOT/build/armsx2-kit.log"
if ! xcodebuild -project "$BUILD/ARMSX2iOS.xcodeproj" -target ARMSX2iOS -configuration Release -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" ONLY_ACTIVE_ARCH=YES \
  build > "$LOG" 2>&1; then
  echo "== Échec de compilation, erreurs :" >&2
  grep -E -B2 -A6 "error:|fatal error|Undefined symbols|ld: " "$LOG" | head -n 400 >&2
  tail -n 60 "$LOG" >&2
  exit 1
fi
tail -n 5 "$LOG"

FW="$(find "$BUILD" -path '*Release-iphoneos*' -name 'ARMSX2iOS.framework' -type d | head -n 1)"
[ -n "$FW" ] || { echo "ARMSX2iOS.framework introuvable" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$(dirname "$OUT")"
cp -R "$FW" "$OUT"
ls -la "$OUT" | head -40
du -sh "$OUT"
nm -gU "$OUT/ARMSX2iOS" | grep retrova_ps2 || { echo "fonctions retrova_ps2_* absentes" >&2; exit 1; }
echo "== OK"
