#!/usr/bin/env bash
# Construit libretrovachd.a : conversion CHD (moteur CHD de MAME) + extraction .7z (LZMA SDK de MAME).
# Usage : build_chd_lib.sh <dossier_sortie>   (CC, CXX, AR, CFLAGS_EXTRA peuvent être fournis)
set -euo pipefail

MAME_SHA="20d278a27f121c8ef0ca561622267775fa9cab9d"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/Vendor/chd}"
SRC="$ROOT/build/mame-src"
OBJ="$ROOT/build/chd-obj"
CC="${CC:-cc}"; CXX="${CXX:-c++}"; AR="${AR:-ar}"
EXTRA="${CFLAGS_EXTRA:-}"

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin https://github.com/mamedev/mame.git
  git -C "$SRC" sparse-checkout set --no-cone /src/lib/util/ /src/osd/ /3rdparty/lzma/C/ /3rdparty/flac/ /3rdparty/zstd/lib/ /3rdparty/utf8proc/
fi
git -C "$SRC" fetch -q --depth 1 --filter=blob:none origin "$MAME_SHA"
git -C "$SRC" checkout -q -f FETCH_HEAD

# Correctif Rétrova : sur des données FLAC abîmées, le décodeur de MAME boucle sans fin
# (fin de flux atteinte sans assez d'échantillons). On s'arrête dès que le flux est terminé ou en erreur.
perl -0pi -e 's/if \(!FLAC__stream_decoder_process_single\(m_decoder\)\)/if (!FLAC__stream_decoder_process_single(m_decoder) || FLAC__stream_decoder_get_state(m_decoder) >= FLAC__STREAM_DECODER_END_OF_STREAM)/g' "$SRC/src/lib/util/flac.cpp"
grep -q "FLAC__STREAM_DECODER_END_OF_STREAM" "$SRC/src/lib/util/flac.cpp"

# Zstandard (CHD des jeux PS3, plusieurs Go) : niveau 13 au lieu du maximum. Presque la même taille, bien plus rapide
# à produire sur un iPhone ; la relecture en jeu est la même.
perl -0pi -e 's/ZSTD_initCStream\(m_stream, ZSTD_maxCLevel\(\)\)/ZSTD_initCStream(m_stream, 13)/' "$SRC/src/lib/util/chdcodec.cpp"
grep -q "ZSTD_initCStream(m_stream, 13)" "$SRC/src/lib/util/chdcodec.cpp"

rm -rf "$OBJ"; mkdir -p "$OBJ" "$OUT"
M="$SRC"
COMMON="-O2 -fPIC -DNDEBUG $EXTRA"
DEFS_FLAC="-DHAVE_CONFIG_H -DENABLE_64_BIT_WORDS=1 -DOGG_FOUND=0 -DFLAC__HAS_OGG=0 -DHAVE_LROUND=1 -DHAVE_INTTYPES_H -DHAVE_STDBOOL_H -DHAVE_STDINT_H -DHAVE_STDIO_H -DHAVE_STDLIB_H -DHAVE_STRING_H -DCPU_IS_BIG_ENDIAN=0 -DCPU_IS_LITTLE_ENDIAN=1 -DWORDS_BIGENDIAN=0 -DFLAC__NO_DLL -DFLAC__NO_ASM"
INC_UTIL="-I$M/src/osd -I$M/src/lib/util -I$M/3rdparty -I$M/3rdparty/flac/include -I$M/3rdparty/zstd/lib -I$M/3rdparty/utf8proc"

compile() { # compilateur, fichier, options…
  local cc="$1" f="$2"; shift 2
  local o="$OBJ/$(echo "$f" | sed "s|$M/||; s|$ROOT/||; s|/|_|g").o"
  "$cc" $COMMON "$@" -c "$f" -o "$o"
}

echo "== LZMA"
for f in Alloc CpuArch LzFind LzmaDec LzmaEnc Lzma2Dec Bra Bra86 BraIA64 Bcj2 Delta Ppmd7 Ppmd7Dec 7zAlloc 7zArcIn 7zBuf 7zBuf2 7zCrc 7zCrcOpt 7zDec 7zFile 7zStream; do
  compile "$CC" "$M/3rdparty/lzma/C/$f.c" -DZ7_ST -DZ7_PPMD_SUPPORT
done
echo "== FLAC"
for f in bitmath bitreader bitwriter cpu crc fixed float format lpc md5 memory stream_decoder stream_encoder stream_encoder_framing window; do
  compile "$CC" "$M/3rdparty/flac/src/libFLAC/$f.c" $DEFS_FLAC -I"$M/3rdparty/flac/src/libFLAC/include" -I"$M/3rdparty/flac/include" -I"$M/3rdparty/flac"
done
echo "== zstd"
for f in "$M"/3rdparty/zstd/lib/common/*.c "$M"/3rdparty/zstd/lib/compress/*.c "$M"/3rdparty/zstd/lib/decompress/*.c; do
  compile "$CC" "$f" -DZSTD_DISABLE_ASM -DZSTD_MULTITHREAD=0
done
echo "== utf8proc"
compile "$CC" "$M/3rdparty/utf8proc/utf8proc.c" -DUTF8PROC_STATIC
echo "== util MAME"
for f in avhuff bitmap palette cdrom chd chdcodec corefile corestr flac harddisk hashing huffman ioprocs ioprocsfill ioprocsvec md5 multibyte path strformat unicode vecstream; do
  [ -f "$M/src/lib/util/$f.cpp" ] && compile "$CXX" "$M/src/lib/util/$f.cpp" -std=c++20 $INC_UTIL -DUTF8PROC_STATIC -DFLAC__NO_DLL -DCRLF=2
done
echo "== osd"
for f in osdcore osdsync strconv modules/file/posixfile modules/file/posixdir; do
  compile "$CXX" "$M/src/osd/$f.cpp" -std=c++20 -I"$M/src/osd" -I"$M/src/lib/util" -I"$M/src/lib" -DSDLMAME_UNIX -DOSD_NO_GDB -DCRLF=2
done
echo "== Rétrova"
compile "$CXX" "$ROOT/chdtool/retrova_chd.cpp" -std=c++20 $INC_UTIL -DCRLF=2
compile "$CXX" "$ROOT/chdtool/retrova_chd_stubs.cpp" -std=c++20 -I"$M/src/osd" -I"$M/src/lib/util" -I"$M/src/lib" -DCRLF=2
compile "$CC" "$ROOT/chdtool/Retrova7z.c" -I"$ROOT/Retrova/Core" -I"$M/3rdparty/lzma/C" -DZ7_ST -DZ7_PPMD_SUPPORT

rm -f "$OUT/libretrovachd.a"
"$AR" rcs "$OUT/libretrovachd.a" "$OBJ"/*.o
echo "== OK : $OUT/libretrovachd.a"
