#!/bin/bash
# FreeImage 3.18 n'a pas de CMake : on compile la liste de Makefile.srcs nous-mêmes, pour iOS.
set -euo pipefail
S=$1 P=$2 CC=$3 CXX=$4 ARCHF=$5
cd "$S"
# zlib embarqué : la macro fdopen de zutil.h entre en conflit avec le SDK d'Apple.
perl -0pi -e 's/#\s*define fdopen\(fd,mode\) NULL[^\n]*\n//g' Source/ZLib/zutil.h
# libpng : le vieux test « Mac classique » inclut fp.h, absent depuis longtemps.
perl -pi -e 's/\|\|\s*defined\(TARGET_OS_MAC\)//' Source/LibPNG/pngpriv.h
# LibJXR appelle _byteswap_ulong avant de la définir (strcodec.c) : on la déclare d'avance.
echo 'unsigned int _byteswap_ulong(unsigned int);' > _jxrfix.h
SRCS=$(sed -n 's/^SRCS = //p' Makefile.srcs)
INCS=$(sed -n 's/^INCLUDE = //p' Makefile.srcs)
DEFS="-O2 -fPIC -DOPJ_STATIC -DNO_LCMS -D__ANSI__ -DDISABLE_PERF_MEASUREMENT -DPNG_ARM_NEON_OPT=0 -DFREEIMAGE_LIB -w"
mkdir -p _o
objs=()
fail=0
for f in $SRCS; do
  o=_o/$(echo "$f" | tr '/.' '__').o
  case "$f" in
    *.cpp) $CXX $ARCHF -std=c++11 $DEFS $INCS -c "$f" -o "$o" || { echo "ÉCHEC $f"; fail=1; } ;;
    *.c)   $CC  $ARCHF -std=gnu99 -include unistd.h -include wchar.h -include "$S/_jxrfix.h" $DEFS $INCS -c "$f" -o "$o" || { echo "ÉCHEC $f"; fail=1; } ;;
  esac
  objs+=("$o")
done
[ $fail = 0 ] || exit 1
mkdir -p "$P/lib" "$P/include"
xcrun ar rcs "$P/lib/libfreeimage.a" "${objs[@]}"
cp Source/FreeImage.h "$P/include/"
