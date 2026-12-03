#!/usr/bin/env bash
# Construit le cœur PS2 ARMSX2 (PCSX2 pour ARM64, JIT iOS 26+/TXM compatible universal.js)
# pour iPhone, avec les scripts officiels du projet, puis rassemble les bibliothèques statiques.
set -euo pipefail

ARMSX2_SHA="6e660f4a5f9610c1ecbdabcbc5c1c8194224d1a1"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/armsx2-src"
OUT="$ROOT/Vendor/ARMSX2"

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin https://github.com/ARMSX2/ARMSX2.git
fi
git -C "$SRC" fetch -q --depth 1 origin "$ARMSX2_SHA"
git -C "$SRC" checkout -q -f FETCH_HEAD
git -C "$SRC" submodule update --init --recursive --depth 1 --jobs 8

echo "== Cœur ARMSX2 (iphoneos, Release)"
bash "$SRC/platforms/ios/scripts/build-ios-core.sh" device

CORE="$SRC/platforms/ios/build/core-device"
rm -rf "$OUT"; mkdir -p "$OUT/lib"
find "$CORE" -name '*.a' -exec cp {} "$OUT/lib/" \;
cp "$CORE/armsx2-core.cmake" "$OUT/" 2>/dev/null || true
ls -la "$OUT/lib" | head -50
du -sh "$OUT"
echo "== OK"
