#!/usr/bin/env bash
# Construit le moteur de la première Xbox : XboxCore.framework (xemu, version iPhone de DukeX, adaptée par Xenith :
# voir xboxkit/xenith/LISEZMOI.md), XboxKit.framework (l'hôte de Rétrova, fonctions C retrova_xbox_*) et
# MoltenVK.framework, que xemu charge au premier jeu.
set -euo pipefail

MOLTENVK_TAG=v1.4.2
MOLTENVK_SHA=b5d947b1660e6e9fed40b9cd2387e160aaab9e80b775c0cef7e14059405178c1
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KIT="$ROOT/xboxkit/xenith"
WORK="$ROOT/build/xbox"
V="$ROOT/Vendor"
export XBOX_JOBS="${XBOX_JOBS:-$(sysctl -n hw.logicalcpu)}"
mkdir -p "$WORK/host" "$V"

echo "== Sources"
bash "$KIT/fetch.sh" "$WORK/src"
python3 "$KIT/stage.py" "$WORK/src" "$WORK/source"

echo "== MoltenVK"
T="$WORK/MoltenVK-ios-$MOLTENVK_TAG.tar"
[ -f "$T" ] || curl -fsSL --retry 3 -o "$T" "https://github.com/KhronosGroup/MoltenVK/releases/download/$MOLTENVK_TAG/MoltenVK-ios.tar"
echo "$MOLTENVK_SHA  $T" | shasum -a 256 -c
rm -rf "$WORK/moltenvk"; mkdir -p "$WORK/moltenvk"; tar xf "$T" -C "$WORK/moltenvk"
MVK="$(find "$WORK/moltenvk" -type d -path '*dynamic*ios-arm64/MoltenVK.framework' | head -1)"
[ -n "$MVK" ] || { find "$WORK/moltenvk" -maxdepth 6 | head -40; echo "MoltenVK.framework introuvable" >&2; exit 1; }

echo "== Moteur"
bash "$KIT/core/build-core.sh" ios "$WORK" | tee "$WORK/core.txt"
LIB="$(tail -1 "$WORK/core.txt")"
[ -f "$LIB" ] || { echo "bibliothèque du moteur introuvable" >&2; exit 1; }

echo "== Hôte"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
FLAGS=(-target arm64-apple-ios26.0 -isysroot "$SDK" -std=c++20 -O2 -fvisibility=hidden -Wall)
xcrun clang++ "${FLAGS[@]}" -fobjc-arc -c "$ROOT/xboxkit/RetrovaXboxHost.mm" -o "$WORK/host/host.o"
xcrun clang++ "${FLAGS[@]}" -c "$KIT/part/files.cpp" -o "$WORK/host/files.o"
xcrun clang++ "${FLAGS[@]}" -dynamiclib -install_name @rpath/XboxKit.framework/XboxKit -Wl,-dead_strip -fobjc-arc \
  "$WORK/host/host.o" "$WORK/host/files.o" -framework Foundation -framework UIKit -framework QuartzCore \
  -framework CoreGraphics -framework AVFoundation -o "$WORK/host/XboxKit"

echo "== Frameworks"
plist() {
  cat > "$V/$1.framework/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$1</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.$2</string>
  <key>CFBundleName</key><string>$1</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>0.8.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
  <key>MinimumOSVersion</key><string>26.0</string>
</dict>
</plist>
PL
}
rm -rf "$V/XboxKit.framework" "$V/XboxCore.framework" "$V/MoltenVK.framework"
mkdir -p "$V/XboxKit.framework" "$V/XboxCore.framework"
cp "$WORK/host/XboxKit" "$V/XboxKit.framework/XboxKit"
cp "$LIB" "$V/XboxCore.framework/XboxCore"
install_name_tool -id @rpath/XboxCore.framework/XboxCore "$V/XboxCore.framework/XboxCore"
xcrun strip -x "$V/XboxCore.framework/XboxCore" "$V/XboxKit.framework/XboxKit"
cp "$KIT/COPYING" "$V/XboxCore.framework/LICENSE-xemu.txt"
cp "$KIT/LISEZMOI.md" "$V/XboxKit.framework/CREDITS.txt"
plist XboxKit xboxkit; plist XboxCore xboxcore
cp -R "$MVK" "$V/MoltenVK.framework"
rm -rf "$V/MoltenVK.framework/Headers" "$V/MoltenVK.framework/Modules" "$V/MoltenVK.framework/_CodeSignature"
for f in XboxKit XboxCore MoltenVK; do du -sh "$V/$f.framework"; ls "$V/$f.framework"; otool -L "$V/$f.framework/$f"; done
plutil -p "$V/MoltenVK.framework/Info.plist"
nm -gU "$V/XboxKit.framework/XboxKit" | grep -c retrova_xbox_ | grep -qx 18 || { nm -gU "$V/XboxKit.framework/XboxKit"; echo "fonctions retrova_xbox_* : nombre inattendu" >&2; exit 1; }
nm -gU "$V/XboxCore.framework/XboxCore" | grep -c _XboxCore | grep -qx 15 || { nm -gU "$V/XboxCore.framework/XboxCore" | head -40; echo "fonctions XboxCore* : nombre inattendu" >&2; exit 1; }
echo "== OK"
