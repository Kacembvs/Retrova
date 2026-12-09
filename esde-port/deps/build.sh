#!/bin/bash
# Rétrova — compile pour iOS (arm64, iOS 16) les bibliothèques dont le moteur d'ES-DE a besoin.
# Usage : build.sh <bibliothèque>. Résultat dans out/<bibliothèque> (include + lib).
set -euo pipefail
LIB=$1
ROOT=$PWD
P=$ROOT/out/$LIB
W=$ROOT/work/$LIB
mkdir -p "$P" "$W"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
CLANG=$(xcrun --sdk iphoneos -f clang)
CLANGXX=$(xcrun --sdk iphoneos -f clang++)
MIN=16.0
ARCHF="-arch arm64 -isysroot $SDK -miphoneos-version-min=$MIN"
J=$(sysctl -n hw.ncpu)

fetch() { # url fichier
  for i in 1 2 3; do curl -fsSL --retry 3 -o "$W/$2" "$1" && return 0; sleep 5; done; return 1
}
cm() { # dossier-source [options…]
  local s=$1; shift
  cmake -S "$s" -B "$s/_ios" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY -DCMAKE_INSTALL_PREFIX="$P" \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON "$@"
  cmake --build "$s/_ios" --config Release -j "$J"
  cmake --install "$s/_ios" --config Release
}
iosenv() {
  export CC="$CLANG $ARCHF" CXX="$CLANGXX $ARCHF" CFLAGS="-O2" CXXFLAGS="-O2" LDFLAGS="$ARCHF"
}

case "$LIB" in
sdl2)
  fetch https://github.com/libsdl-org/SDL/releases/download/release-2.30.10/SDL2-2.30.10.tar.gz s.tgz
  tar xf "$W/s.tgz" -C "$W"
  cm "$W/SDL2-2.30.10" -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST=OFF ;;
fonts)
  fetch https://download.savannah.gnu.org/releases/freetype/freetype-2.13.3.tar.xz f.txz
  fetch https://github.com/harfbuzz/harfbuzz/releases/download/10.1.0/harfbuzz-10.1.0.tar.xz h.txz
  tar xf "$W/f.txz" -C "$W"; tar xf "$W/h.txz" -C "$W"
  cm "$W/freetype-2.13.3" -DFT_DISABLE_ZLIB=ON -DFT_DISABLE_BZIP2=ON -DFT_DISABLE_PNG=ON \
     -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON
  cm "$W/harfbuzz-10.1.0" -DHB_HAVE_FREETYPE=ON -DHB_BUILD_SUBSET=OFF -DHB_BUILD_UTILS=OFF \
     -DFREETYPE_LIBRARY="$P/lib/libfreetype.a" -DFREETYPE_INCLUDE_DIR_ft2build="$P/include/freetype2" \
     -DFREETYPE_INCLUDE_DIR_freetype2="$P/include/freetype2" ;;
pugixml)
  fetch https://github.com/zeux/pugixml/releases/download/v1.14/pugixml-1.14.tar.gz p.tgz
  tar xf "$W/p.tgz" -C "$W"
  cm "$W/pugixml-1.14" -DPUGIXML_BUILD_TESTS=OFF ;;
libgit2)
  fetch https://github.com/libgit2/libgit2/archive/refs/tags/v1.8.4.tar.gz g.tgz
  tar xf "$W/g.tgz" -C "$W"
  # libgit2 ne cherche le TLS d'Apple que sur « Darwin » (macOS) : on l'ouvre à iOS.
  grep -rl 'CMAKE_SYSTEM_NAME MATCHES "Darwin"' "$W/libgit2-1.8.4/cmake" "$W/libgit2-1.8.4/CMakeLists.txt" \
    | xargs perl -pi -e 's/CMAKE_SYSTEM_NAME MATCHES "Darwin"/APPLE/g' || true
  # zlib embarqué : même conflit fdopen qu'avec FreeImage.
  perl -0pi -e 's/#\s*define fdopen\(fd,mode\) NULL[^\n]*\n//g' "$W/libgit2-1.8.4/deps/zlib/zutil.h"
  cm "$W/libgit2-1.8.4" -DUSE_HTTPS=SecureTransport -DUSE_SSH=OFF -DBUILD_TESTS=OFF -DBUILD_CLI=OFF \
     -DREGEX_BACKEND=builtin -DUSE_HTTP_PARSER=builtin -DUSE_BUNDLED_ZLIB=ON -DUSE_ICONV=OFF \
     -DCOREFOUNDATION_INCLUDE_DIR="$SDK/System/Library/Frameworks/CoreFoundation.framework/Headers" \
     -DCOREFOUNDATION_LIBRARIES="-framework CoreFoundation" -DCOREFOUNDATION_LDFLAGS="-framework CoreFoundation" \
     -DSECURITY_INCLUDE_DIR="$SDK/System/Library/Frameworks/Security.framework/Headers" \
     -DSECURITY_LIBRARIES="-framework Security" -DSECURITY_LDFLAGS="-framework Security" ;;
curl)
  # 8.14.1 : dernière version avec SecureTransport (TLS d'Apple, rien d'autre à embarquer).
  fetch https://curl.se/download/curl-8.14.1.tar.xz c.txz
  tar xf "$W/c.txz" -C "$W"
  cm "$W/curl-8.14.1" -DCURL_USE_SECTRANSP=ON -DCURL_USE_OPENSSL=OFF -DBUILD_CURL_EXE=OFF \
     -DCURL_USE_LIBPSL=OFF -DUSE_LIBIDN2=OFF -DCURL_BROTLI=OFF -DCURL_ZSTD=OFF -DUSE_NGHTTP2=OFF \
     -DCURL_DISABLE_LDAP=ON -DBUILD_TESTING=OFF -DBUILD_LIBCURL_DOCS=OFF -DBUILD_MISC_DOCS=OFF \
     -DENABLE_CURL_MANUAL=OFF -DCURL_USE_LIBSSH2=OFF ;;
icu)
  fetch https://github.com/unicode-org/icu/releases/download/release-76-1/icu4c-76_1-src.tgz i.tgz
  tar xf "$W/i.tgz" -C "$W"
  mkdir -p "$W/host" "$W/ios"
  (cd "$W/host" && ../icu/source/runConfigureICU MacOSX --disable-tests --disable-samples && make -j "$J")
  # Données réduites : ES-DE ne se sert d'ICU que pour les majuscules/minuscules (tables dans le code d'ICU) et
  # le découpage en mots (brkitr, repli prévu par ES-DE si absent). On retire collation, langues, régions,
  # fuseaux, monnaies, unités, translittération, convertisseurs, locales (sauf racine et anglais) et
  # dictionnaires de mots. En cas d'échec, les données complètes sont gardées.
  DAT="$W/icu/source/data/in/icudt76l.dat"
  ls -l "$DAT"
  ( export DYLD_LIBRARY_PATH="$W/host/lib"
    PKG="$W/host/bin/icupkg"
    "$PKG" -l "$DAT" | tr -d '\r' > "$W/icu-items.txt"
    { grep -E '^(coll|curr|lang|region|zone|unit|rbnf|translit)/' "$W/icu-items.txt"
      grep -E '^[a-z]{2,3}(_[A-Za-z0-9]+)*\.res$' "$W/icu-items.txt" | grep -Ev '^(en|en_US)\.res$'
      grep -E '\.cnv$' "$W/icu-items.txt"
      grep -E '^brkitr/.*\.dict$' "$W/icu-items.txt"
    } > "$W/icu-remove.txt"
    echo "ICU : $(wc -l < "$W/icu-items.txt") éléments, $(wc -l < "$W/icu-remove.txt") à retirer ; exemples :"
    head -3 "$W/icu-items.txt" | sed 's/^/ICU :   /'
    cp "$DAT" "$W/icudt-small.dat"
    if ! "$PKG" -r "$W/icu-remove.txt" "$W/icudt-small.dat" 2>&1 | sed 's/^/ICU : icupkg : /'; then :; fi
    # Repli : retrait par familles (une étoile par motif, comme le permet icupkg)
    for pattern in 'coll/*' 'curr/*' 'lang/*' 'region/*' 'zone/*' 'unit/*' 'rbnf/*' 'translit/*' '*.cnv' 'brkitr/*.dict'; do
      "$PKG" -r "$pattern" "$W/icudt-small.dat" 2>&1 | sed "s|^|ICU : $pattern : |" | head -3
    done
    ls -l "$W/icudt-small.dat" | sed 's/^/ICU : réduit : /'
    "$PKG" -l "$W/icudt-small.dat" > /dev/null 2>&1 || exit 1
    mv "$W/icudt-small.dat" "$DAT"
  ) || echo "ICU : réduction impossible, données complètes gardées"
  ls -l "$DAT"
  (cd "$W/ios" && iosenv && ../icu/source/configure --host=aarch64-apple-darwin --with-cross-build="$W/host" \
     --enable-static --disable-shared --disable-tools --disable-tests --disable-samples --disable-extras \
     --with-data-packaging=static --prefix="$P" && make -j "$J" && make install) ;;
ffmpeg)
  # LGPL, sans aucun composant GPL : réuni ensuite dans ESDELibs.framework (dynamique, remplaçable).
  fetch https://ffmpeg.org/releases/ffmpeg-7.1.tar.xz f.txz
  tar xf "$W/f.txz" -C "$W"
  (cd "$W/ffmpeg-7.1" && ./configure --prefix="$P" --enable-cross-compile --target-os=darwin --arch=aarch64 \
     --cc="$CLANG" --sysroot="$SDK" --extra-cflags="$ARCHF" --extra-ldflags="$ARCHF" \
     --enable-static --disable-shared --disable-lzma --disable-programs --disable-doc \
     --disable-debug --disable-avdevice --disable-postproc --disable-network --enable-videotoolbox \
     --enable-audiotoolbox && make -j "$J" && make install) ;;
gettext)
  fetch https://ftp.gnu.org/pub/gnu/gettext/gettext-0.22.5.tar.xz g.txz
  tar xf "$W/g.txz" -C "$W"
  (cd "$W/gettext-0.22.5/gettext-runtime" && iosenv && ./configure --host=aarch64-apple-darwin --prefix="$P" \
     --enable-static --disable-shared --disable-java --disable-libasprintf --disable-csharp --disable-nls-tools \
     && make -C intl -j "$J" && make -C intl install) ;;
freeimage)
  fetch https://downloads.sourceforge.net/project/freeimage/Source%20Distribution/3.18.0/FreeImage3180.zip fi.zip
  (cd "$W" && unzip -q fi.zip)
  bash "$ROOT/esde-port/deps/freeimage.sh" "$W/FreeImage" "$P" "$CLANG" "$CLANGXX" "$ARCHF" ;;
svg-lottie)
  git clone -q --depth 1 https://github.com/RetroDECK/ES-DE.git "$W/esde"
  cm "$W/esde/external/lunasvg"
  cm "$W/esde/external/rlottie" -DLOTTIE_MODULE=OFF -DLOTTIE_TEST=OFF -DLOTTIE_THREAD=ON -DLIB_INSTALL_DIR="$P/lib"
  ;;
*) echo "inconnu : $LIB"; exit 1 ;;
esac
echo "== $LIB :"; find "$P/lib" -maxdepth 1 \( -name '*.a' -o -name '*.dylib' \) -exec ls -l {} \;
