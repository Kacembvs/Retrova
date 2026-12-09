#!/bin/bash
# Rétrova — construit Vendor/ESDEKit.framework (moteur d'ES-DE) et Vendor/ESDELibs.framework (FFmpeg +
# libintl, LGPL : bibliothèque dynamique à part, remplaçable).
# Prérequis : out/<bibliothèque> rempli par esde-port/deps/build.sh, ES-DE cloné dans esde/.
set -euo pipefail
ROOT=$PWD
K=$ROOT/esde-port/kit
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CLANG=$(xcrun --sdk iphoneos -f clang)
ARCHF="-arch arm64 -isysroot $SDK -miphoneos-version-min=16.0"
D=$ROOT/work/deps
L=$ROOT/work/libs
rm -rf "$D" "$L" "$ROOT/work/kit" && mkdir -p "$D" "$L" "$ROOT/Vendor"
for lib in out/*; do cp -R "$lib"/. "$D"/; done

python3 "$K/patch_esde.py" esde

# 1. ESDELibs.framework : FFmpeg + libintl réunis dans une bibliothèque dynamique.
F=$L/ESDELibs.framework
mkdir -p "$F"
# Les bibliothèques statiques de FFmpeg partagent quelques fichiers internes (half2float…) : on ne force
# pas tout, on demande seulement leurs fonctions publiques ; le reste suit selon les besoins.
LGPL_LIBS="avfilter avformat avcodec swscale swresample avutil"
for l in $LGPL_LIBS; do nm -gU "$D/lib/lib$l.a" 2>/dev/null; done | awk 'NF>=3 {print $3}' \
  | grep -E '^_(av|avcodec|avformat|avfilter|avio|avsubtitle|swr|sws)_' | sort -u | sed 's/^/-Wl,-u,/' > "$L/ffmpeg-api.rsp"
nm -gU "$D/lib/libintl.a" | awk 'NF>=3 {print $3}' | grep -E '^_libintl_' | sort -u | sed 's/^/-Wl,-u,/' >> "$L/ffmpeg-api.rsp"
echo "ESDELibs : $(wc -l < "$L/ffmpeg-api.rsp") fonctions publiques"
"$CLANG" $ARCHF -dynamiclib -install_name @rpath/ESDELibs.framework/ESDELibs -o "$F/ESDELibs" \
  @"$L/ffmpeg-api.rsp" "$D"/lib/libavfilter.a "$D"/lib/libavformat.a "$D"/lib/libavcodec.a \
  "$D"/lib/libswscale.a "$D"/lib/libswresample.a "$D"/lib/libavutil.a "$D"/lib/libintl.a \
  -framework Foundation -framework CoreFoundation -framework CoreMedia -framework CoreVideo \
  -framework VideoToolbox -framework AudioToolbox -framework Security -framework Metal \
  -framework CoreImage -framework CoreGraphics \
  -lz -lbz2 -liconv
cat > "$F/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ESDELibs</string>
<key>CFBundleIdentifier</key><string>com.kacembvs.retrova.esdelibs</string>
<key>CFBundleName</key><string>ESDELibs</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleSupportedPlatforms</key><array><string>iPhoneOS</string></array>
<key>MinimumOSVersion</key><string>16.0</string>
</dict></plist>
PL

# 2. ESDEKit.framework : le moteur d'ES-DE.
cmake -S "$K" -B "$ROOT/work/kit" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DCMAKE_BUILD_TYPE=Release -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
  -DESDE_SRC="$ROOT/esde" -DDEPS="$D" -DLIBS_DIR="$L"
cmake --build "$ROOT/work/kit" -j "$(sysctl -n hw.ncpu)" -- -k 2>&1 | grep -E "error|Error|warning: unable|Linking|Built target" || true
test -f "$ROOT/work/kit/ESDEKit.framework/ESDEKit" || { echo "::error title=ESDEKit::liaison impossible"; \
  cmake --build "$ROOT/work/kit" -j 4 -- -k 2>&1 | grep -E "error|Undefined|referenced from|duplicate symbol" | sort | uniq -c | sort -rn | head -150; exit 1; }
K2=$L/ESDEKit.framework
cp -R "$ROOT/work/kit/ESDEKit.framework" "$K2"

# 3. Ressources d'ES-DE dans le framework : polices, images, sons, certificats, traductions (françaises
#    comprises), systèmes de Rétrova et thème Linear (MIT) livré d'office.
# Pas « resources » : l'iPhone (insensible à la casse) le prend pour un framework macOS et refuse l'app.
R=$K2/esde-data
mkdir -p "$R"
cp -R esde/resources/. "$R"/
rm -rf "$R/systems"/{android,haiku,linux,linuxarm,unix,windows}
python3 "$K/make_systems.py" esde/resources/systems/macos/es_systems.xml "$R/systems/macos/es_systems.xml"
# Manette tactile : dessins pour les autres types de manette d'ES-DE (PlayStation, Switch, Super Nintendo…),
# assemblés à partir des dessins d'ES-DE (manette tactile + icônes d'aide).
python3 -I "$K/make_overlay_variants.py" esde/resources "$R/graphics/overlay"
MSGFMT=$(brew --prefix gettext)/bin/msgfmt
for po in esde/locale/po/*.po; do
  loc=$(basename "$po" .po)
  mkdir -p "$R/locale/$loc/LC_MESSAGES"
  "$MSGFMT" -c -o "$R/locale/$loc/LC_MESSAGES/$loc.mo" "$po"
done
mkdir -p "$R/themes"
cp -R esde/themes/linear-es-de "$R/themes/"
# Badge « jeu resté dans iCloud » (Rétrova) : style des badges d'ES-DE par défaut, et style de Linear pour Linear.
cp "$K/assets/badge_cloud.svg" "$R/graphics/badge_cloud.svg"
cp "$K/assets/badge-cloud.svg" "$R/themes/linear-es-de/assets/badges/badge-cloud.svg"
python3 - "$R/themes/linear-es-de/theme.xml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
a = '<customBadgeIcon badge="manual">./assets/badges/badge-manual.svg</customBadgeIcon>\n'
assert s.count(a) == 1, "Linear : ligne du badge manuel introuvable"
i = s.index(a)
indent = s[s.rindex("\n", 0, i) + 1:i]
s = s.replace(a, a + indent + '<customBadgeIcon badge="cloud">./assets/badges/badge-cloud.svg</customBadgeIcon>\n')
open(p, "w").write(s)
PY
cp esde/LICENSE "$K2/LICENSE-ES-DE.txt"

rm -rf Vendor/ESDEKit.framework Vendor/ESDELibs.framework
cp -R "$K2" Vendor/ && cp -R "$F" Vendor/
otool -L Vendor/ESDEKit.framework/ESDEKit | head -40
du -sh Vendor/ESDEKit.framework Vendor/ESDELibs.framework
nm -gU Vendor/ESDEKit.framework/ESDEKit | grep retrova_esde_run
