#!/usr/bin/env bash
# Construit un cœur libretro « simple » (sans JIT) pour iOS arm64 et l'emballe en Vendor/<Nom>.framework.
#   bash scripts/build_libretro_core.sh snes9x | genesis | mgba | fbneo | beetle-psx | fceumm | pce | picodrive
#                                       | mupen64 | ppsspp | melonds
set -euo pipefail

CORE="${1:?nom du cœur}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(xcrun -sdk iphoneos --show-sdk-path)"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc)"

case "$CORE" in
  snes9x)       REPO=libretro/snes9x;          SHA=204ea1c0b851f960cbf223075eb1c25641cb483c; NAME=Snes9x ;;
  genesis)      REPO=libretro/Genesis-Plus-GX; SHA=51348f65738b0c75f4b8b4488fbc67645e3769af; NAME=GenesisPlusGX ;;
  mgba)         REPO=libretro/mgba;            SHA=1cf9aba08f86ce07e855cb255bfc254c56e24cd8; NAME=mGBA ;;
  beetle-psx)   REPO=libretro/beetle-psx-libretro; SHA=7f773418f1d2b968aaeb5b02192fd0063a29c711; NAME=BeetlePSXHW ;;
  fbneo)        REPO=libretro/FBNeo;           SHA=c1a73a6b35c6405c1f11d77afb2bdd9031bb8fa9; NAME=FBNeo ;;
  fceumm)       REPO=libretro/libretro-fceumm; SHA=fb919fb6fa881aaa6279b765d480220579e5c606; NAME=FCEUmm ;;
  pce)          REPO=libretro/beetle-pce-fast-libretro; SHA=2e08e70fdb558ad865b738d48ffab5b03c4716e7; NAME=BeetlePCEFast ;;
  picodrive)    REPO=libretro/picodrive;       SHA=1890c2932234c9d30f4cd3851d02228baae8f09e; NAME=PicoDrive ;;
  mupen64)      REPO=libretro/mupen64plus-libretro-nx; SHA=8623e490a8773fcb6c10f424cebbdb0ac44e88ea; NAME=Mupen64Plus ;;
  ppsspp)       REPO=hrydgard/ppsspp;          SHA=35d5a3a11c52718c4b4fb2cac91f64f799b56412; NAME=PPSSPP ;;
  melonds)      REPO=libretro/melonDS;         SHA=4081e8358e66f1ea11879560be6b813dfeaab75a; NAME=melonDS ;;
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

# Vieux zlib / libpng embarqués : sous iOS, TARGET_OS_MAC est défini et ils se croient sur l'ancien Mac OS
# (fdopen remplacé par NULL, <fp.h> introuvable). On retire ces deux branches obsolètes.
find "$WORK" \( -name zutil.h -o -name pngpriv.h \) -not -path '*/.git/*' | while read -r f; do
  sed -i '' -e 's/^#[[:space:]]*define fdopen(fd,mode) NULL.*$//' \
            -e 's/ || defined(TARGET_OS_MAC)//' "$f"
done

echo "== Compilation $NAME ($SHA)"
case "$CORE" in
  snes9x)
    make -C "$WORK/libretro" platform=ios-arm64 IOSSDK="$SDK" -j"$JOBS" 2>&1 | tail -n 30
    DYLIB="$(find "$WORK/libretro" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  genesis)
    make -C "$WORK" -f Makefile.libretro platform=ios-arm64 IOSSDK="$SDK" -j"$JOBS" 2>&1 | tail -n 30
    DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  beetle-psx)
    # Rendu OpenGL ES 3 seulement (pas de Vulkan sur iOS). Certains fichiers utilisent fprintf/stderr
    # sans inclure stdio.h : invisible sous Linux, bloquant avec le SDK iOS.
    CFLAGS="-include stdio.h -include stdlib.h" \
      make -C "$WORK" platform=ios-arm64 HAVE_OPENGL=1 HAVE_VULKAN=0 IOSSDK="$SDK" -j"$JOBS" 2>&1 | tail -n 40
    DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  fbneo)
    make -C "$WORK/src/burner/libretro" platform=ios-arm64 IOSSDK="$SDK" -j"$JOBS" 2>&1 | tail -n 30
    DYLIB="$(find "$WORK/src/burner/libretro" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  fceumm)
    make -C "$WORK" -f Makefile.libretro platform=ios-arm64 IOSSDK="$SDK" -j"$JOBS" 2>&1 | tail -n 30
    DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  pce)
    make -C "$WORK" platform=ios-arm64 IOSSDK="$SDK" -j"$JOBS" 2>&1 | tail -n 30
    DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  picodrive)
    # Sans recompilateurs (SH2 / SVP / Z80 en assembleur ARM 32 bits) : pas de JIT nécessaire
    make -C "$WORK" -f Makefile.libretro platform=ios-arm64 IOSSDK="$SDK" \
      use_sh2drc=0 use_svpdrc=0 use_cyclone=0 use_drz80=0 use_fame=1 use_cz80=1 -j"$JOBS" 2>&1 | tail -n 30
    DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  mupen64)
    # Rendu GLideN64 en OpenGL ES 3 (pas de Vulkan sur iOS : parallel-RDP / RSP désactivés), sans dynarec
    make -C "$WORK" platform=ios-arm64 IOSSDK="$SDK" HAVE_PARALLEL_RDP=0 HAVE_PARALLEL_RSP=0 WITH_DYNAREC= \
      -j"$JOBS" 2>&1 | tail -n 40
    DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  ppsspp)
    # Cœur libretro de PPSSPP (rendu OpenGL ES 3, FFmpeg compilé depuis ses sources). Sans JIT, PPSSPP passe par
    # son interpréteur IR. Le bloc iOS du Makefile vise encore l'ARMv7 : on le corrige pour l'arm64.
    python3 - "$WORK/libretro/Makefile" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
a = s.index("else ifneq (,$(findstring ios,$(platform)))"); b = s.index("else ifeq ($(platform), tvos-arm64)")
blk = s[a:b]
blk = blk.replace("LDFLAGS += -dynamiclib -marm", "LDFLAGS += -dynamiclib")
blk = blk.replace("CPUFLAGS += -DARMv5_ONLY -DARM", "")
blk = blk.replace("TARGET_ARCH = arm", "TARGET_ARCH = arm64")
blk = re.sub(r"-miphoneos-version-min=[0-9.]+", "-miphoneos-version-min=16.0", blk)
open(p, "w").write(s[:a] + blk + s[b:])
PY
    # Compilateurs imposés : sans cela, une partie du code partait avec le SDK macOS
    make -C "$WORK/libretro" platform=ios-arm64 IOSSDK="$SDK" \
      CC="clang -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0" \
      CXX="clang++ -arch arm64 -isysroot $SDK -miphoneos-version-min=16.0" -j"$JOBS" 2>&1 | grep -E "error|Error|\.dylib" | head -n 60
    DYLIB="$(find "$WORK/libretro" -maxdepth 1 -name 'ppsspp_libretro*.dylib' | head -n 1)" ;;
  melonds)
    # melonDS (version libretro) : rendu logiciel, sans JIT
    make -C "$WORK" platform=ios-arm64 IOSSDK="$SDK" HAVE_OPENGL=0 HAVE_OPENGLES3=0 JIT_ARCH= -j"$JOBS" 2>&1 | tail -n 40
    DYLIB="$(find "$WORK" -maxdepth 1 -name '*libretro*.dylib' | head -n 1)" ;;
  mgba)
    cmake -S "$WORK" -B "$WORK/build-ios" -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
      -DBUILD_LIBRETRO=ON -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_SHARED=OFF -DBUILD_STATIC=OFF \
      -DSKIP_LIBRARY=ON -DUSE_DEBUGGERS=OFF -DUSE_GDB_STUB=OFF -DUSE_SQLITE3=OFF -DUSE_ELF=OFF \
      -DUSE_LUA=OFF -DUSE_JSON_C=OFF -DUSE_FFMPEG=OFF -DUSE_ZLIB=OFF -DUSE_LIBZIP=OFF -DUSE_MINIZIP=OFF \
      -DUSE_PNG=OFF -DUSE_EPOXY=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF -DBUILD_GLES3=OFF \
      -DUSE_DISCORD_RPC=OFF -DENABLE_SCRIPTING=OFF 2>&1 | tail -n 20
    cmake --build "$WORK/build-ios" --target mgba_libretro -j"$JOBS" 2>&1 | tail -n 30
    DYLIB="$(find "$WORK/build-ios" -maxdepth 2 \( -name 'mgba_libretro*.dylib' -o -name 'mgba_libretro*.so' \) | head -n 1)" ;;
esac

[ -n "${DYLIB:-}" ] || { echo "bibliothèque du cœur introuvable" >&2; exit 1; }

rm -rf "$OUT"; mkdir -p "$OUT"
cp "$DYLIB" "$OUT/$NAME"
# PPSSPP a besoin de ses ressources (polices, atlas de l'interface) dans system/PPSSPP
if [ "$CORE" = ppsspp ] && [ -d "$WORK/assets" ]; then cp -R "$WORK/assets" "$OUT/assets"; fi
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
