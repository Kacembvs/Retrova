#!/bin/bash
# Compile chaque fichier d'ES-DE pour iOS (arm64), sans lier, et range les erreurs par fichier.
set -u
B=$(brew --prefix)
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
ICU=$(brew --prefix icu4c 2>/dev/null || echo "$B/opt/icu4c")
GETTEXT=$(brew --prefix gettext)
CURL=$(brew --prefix curl)
E=esde
mkdir -p probe-report
INC=(-Iesde-port/stubs -I$E/es-core/src -I$E/es-app/src -I$E/es-pdf-converter/src
     -I$E/external/CImg -I$E/external/glm -I$E/external/lunasvg/include -I$E/external/rapidjson/include
     -I$E/external/rlottie/inc -I$E/external/utfcpp/source
     -I$B/include -I$B/include/freetype2 -I$B/include/harfbuzz -I$ICU/include -I$GETTEXT/include -I$CURL/include)
DEF=(-D__IOS__ -DUSE_OPENGLES -DGLM_FORCE_CXX17 -DGLM_FORCE_XYZW_ONLY -DUSE_BUNDLED_CERTIFICATES)
ok=0; ko=0
: > probe-report/errors.txt
for f in $(find $E/es-core/src $E/es-app/src -name '*.cpp' -o -name '*.mm' -o -name '*.m' | sort); do
  case "$f" in *Android*|*Windows*|*BluetoothStatusApple*) continue;; esac
  lang=(-x c++ -std=c++17)
  case "$f" in *.mm) lang=(-x objective-c++ -std=c++17);; *.m) lang=(-x objective-c);; esac
  if out=$(xcrun --sdk iphoneos clang++ -target arm64-apple-ios16.0 -isysroot "$SDK" "${lang[@]}" -fsyntax-only \
           -w "${DEF[@]}" "${INC[@]}" "$f" 2>&1); then
    ok=$((ok+1))
  else
    ko=$((ko+1))
    { echo "=== $f"; echo "$out" | grep -E "error:" | head -8; } >> probe-report/errors.txt
  fi
done
echo "Fichiers compilés pour iOS : $ok ; en erreur : $ko" | tee probe-report/summary.txt
grep -ho "error: .*" probe-report/errors.txt | sed 's/[0-9]\+//g' | sort | uniq -c | sort -rn | head -40 > probe-report/top-errors.txt
cat probe-report/top-errors.txt
