#!/usr/bin/env bash
# Construit les deux cœurs libretro de la Neo Geo Pocket / Pocket Color, ceux de RetroArch iOS, sans les modifier,
# pour iOS arm64, et les emballe en Vendor/<Nom>.framework.
#   bash scripts/build_ngp_cores.sh race | beetle-ngp
# (script à part : modifier build_libretro_core.sh invaliderait le cache de tous les autres cœurs)
set -euo pipefail

CORE="${1:?nom du cœur}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(xcrun -sdk iphoneos --show-sdk-path)"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc)"

case "$CORE" in
  race)       REPO=libretro/RACE;               SHA=c660d9ab5aafb47aefff90182ca90d319ad9b077; NAME=RACE ;;
  beetle-ngp) REPO=libretro/beetle-ngp-libretro; SHA=a50d5ac288a81f2104ddf43195a4efdd15c72227; NAME=BeetleNGP ;;
  *) echo "cœur inconnu : $CORE" >&2; exit 1 ;;
esac

WORK="$ROOT/build/$CORE-src"
OUT="$ROOT/Vendor/$NAME.framework"

if [ ! -d "$WORK/.git" ]; then
  mkdir -p "$WORK"
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin "https://github.com/$REPO.git"
fi
git -C "$WORK" fetch -q --depth 1 origin "$SHA"
git -C "$WORK" checkout -q -f FETCH_HEAD
git -C "$WORK" submodule update --init --recursive --depth 1 || true

echo "== Compilation $NAME ($SHA)"
# Certains fichiers utilisent fprintf / stderr sans inclure stdio.h : invisible sous Linux, bloquant avec le SDK iOS
CFLAGS="-include stdio.h -include stdlib.h" \
  make -C "$WORK" platform=ios-arm64 IOSSDK="$SDK" -j"$JOBS" 2>&1 | tail -n 40
DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)"
[ -n "${DYLIB:-}" ] || { echo "bibliothèque du cœur introuvable" >&2; exit 1; }

rm -rf "$OUT"; mkdir -p "$OUT"
cp "$DYLIB" "$OUT/$NAME"
install_name_tool -id "@rpath/$NAME.framework/$NAME" "$OUT/$NAME"
cat > "$OUT/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.core.$(echo "$NAME" | tr 'A-Z' 'a-z')</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>16.0</string>
</dict>
</plist>
PLIST
echo "== OK : $OUT"
