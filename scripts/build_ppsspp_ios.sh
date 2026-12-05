#!/usr/bin/env bash
# Cœur PSP (PPSSPP, version libretro) pour iOS arm64, emballé en Vendor/PPSSPP.framework avec ses ressources.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(xcrun -sdk iphoneos --show-sdk-path)"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc)"
REPO=hrydgard/ppsspp
SHA=35d5a3a11c52718c4b4fb2cac91f64f799b56412
NAME=PPSSPP
WORK="$ROOT/build/ppsspp-src"
OUT="$ROOT/Vendor/$NAME.framework"

if [ ! -d "$WORK/.git" ]; then
  mkdir -p "$WORK"
  git -C "$WORK" init -q
  git -C "$WORK" remote add origin "https://github.com/$REPO.git"
fi
git -C "$WORK" fetch -q --depth 1 origin "$SHA"
git -C "$WORK" checkout -q -f FETCH_HEAD
git -C "$WORK" submodule update --init --recursive --depth 1 || true

# Vieux zlib / libpng embarqués : sous iOS, TARGET_OS_MAC les fait se croire sur l'ancien Mac OS
find "$WORK" \( -name zutil.h -o -name pngpriv.h \) -not -path '*/.git/*' | while read -r f; do
  sed -i '' -e 's/^#[[:space:]]*define fdopen(fd,mode) NULL.*$//' -e 's/ || defined(TARGET_OS_MAC)//' "$f"
done

# Lua (débogueur de PPSSPP) : os.execute appelle system(), interdit sur iOS ; ici il échoue proprement
LOSLIB="$WORK/ext/lua/loslib.c"
if [ -f "$LOSLIB" ] && ! grep -q retrova_no_system "$LOSLIB"; then
  perl -pi -e 's/\bsystem\(/retrova_no_system(/g' "$LOSLIB"
  printf '#include <stddef.h>\nstatic int retrova_no_system(const char *cmd) { return cmd ? -1 : 0; }\n' | cat - "$LOSLIB" > "$LOSLIB.tmp"
  mv "$LOSLIB.tmp" "$LOSLIB"
fi

echo "== Compilation $NAME ($SHA)"
    # Cœur libretro de PPSSPP (rendu OpenGL ES 3, FFmpeg compilé depuis ses sources). Sans JIT, PPSSPP passe par
    # son interpréteur IR. Le bloc iOS du Makefile vise encore l'ARMv7 : on le corrige pour l'arm64.
    python3 - "$WORK/libretro/Makefile" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
# « ios-arm64 » contient « arm64 » : la branche Linux arm64, testée avant, l'attrapait (SDK macOS, X11…)
s = s.replace("else ifneq (,$(findstring arm64,$(platform)))",
              "else ifeq ($(findstring ios,$(platform))$(findstring arm64,$(platform)),arm64)", 1)
a = s.index("else ifneq (,$(findstring ios,$(platform)))"); b = s.index("else ifeq ($(platform), tvos-arm64)")
blk = s[a:b]
blk = blk.replace("LDFLAGS += -dynamiclib -marm", "LDFLAGS += -dynamiclib")
blk = blk.replace("CPUFLAGS += -DARMv5_ONLY -DARM", "")
blk = blk.replace("TARGET_ARCH = arm", "TARGET_ARCH = arm64")
blk = re.sub(r"-miphoneos-version-min=[0-9.]+", "-miphoneos-version-min=16.0", blk)
open(p, "w").write(s[:a] + blk + s[b:])
PY
    # cpu_features : pas de <sys/auxv.h> sur iOS (getauxval est propre à Linux) ; hwcaps.c n'y sert à rien
    python3 - "$WORK/libretro/Makefile.common" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace("else ifneq ($(PLATFORM_EXT), win32)\nCOREFLAGS += -DHAVE_STRONG_GETAUXVAL",
              "else ifeq (,$(filter win32 darwin,$(PLATFORM_EXT)))\nCOREFLAGS += -DHAVE_STRONG_GETAUXVAL", 1)
s = s.replace("$(filter win32,$(PLATFORM_EXT)))\nSOURCES_C += \\\n\t$(EXTDIR)/cpu_features/src/hwcaps.c",
              "$(filter win32 darwin,$(PLATFORM_EXT)))\nSOURCES_C += \\\n\t$(EXTDIR)/cpu_features/src/hwcaps.c", 1)
# libpng en NEON : ses fonctions arm ne sont ajoutées que pour l'ARM 32 bits ; l'arm64 en a besoin aussi
s = s.replace("DYNAFLAGS += -D_ARCH_64\n",
              "DYNAFLAGS += -D_ARCH_64\n      SOURCES_C += $(EXTDIR)/libpng17/arm/arm_init.c $(EXTDIR)/libpng17/arm/filter_neon_intrinsics.c\n", 1)
open(p, "w").write(s)
PY
    # Éditeur de liens d'Apple : -dead_strip à la place de l'option GNU --gc-sections
    sed -i '' -e 's/-Wl,--gc-sections/-Wl,-dead_strip/g' "$WORK/libretro/Makefile" "$WORK/libretro/Makefile.common"
    # Compilateurs imposés (SDK iOS) ; MOBILE_DEVICE : pas de system() / ouverture de fichiers façon bureau
    make -k -C "$WORK/libretro" platform=ios-arm64 IOSSDK="$SDK" \
      CC="clang -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0 -DMOBILE_DEVICE -I$WORK/ext/zstd/lib" \
      CXX="clang++ -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0 -DMOBILE_DEVICE -I$WORK/ext/zstd/lib" -j"$JOBS" > "$WORK/build.log" 2>&1 || true
    grep -E "error:" "$WORK/build.log" | sort -u | head -n 80 || true
    # Édition de liens : symboles manquants ou en double
    if [ ! -f "$WORK/libretro/ppsspp_libretro_ios.dylib" ]; then
      echo "== Édition de liens seule (pour voir son message)"
      make -C "$WORK/libretro" platform=ios-arm64 IOSSDK="$SDK" \
        CC="clang -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0 -DMOBILE_DEVICE -I$WORK/ext/zstd/lib" \
        CXX="clang++ -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0 -DMOBILE_DEVICE -I$WORK/ext/zstd/lib" \
        ppsspp_libretro_ios.dylib 2>&1 | grep -v -E "warning:|In file included|note:|^ *[0-9]+ \||^ *\|" | cut -c1-300 | tail -n 60 || true
    fi
    DYLIB="$(find "$WORK/libretro" -maxdepth 1 -name 'ppsspp_libretro*.dylib' | head -n 1)"

[ -n "${DYLIB:-}" ] || { echo "bibliothèque du cœur introuvable" >&2; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$DYLIB" "$OUT/$NAME"
install_name_tool -id "@rpath/$NAME.framework/$NAME" "$OUT/$NAME"
# Ressources (polices, atlas de l'interface) recopiées par Rétrova dans system/PPSSPP
cp -R "$WORK/assets" "$OUT/assets"
cat > "$OUT/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>com.kacembvs.retrova.core.ppsspp</string>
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
