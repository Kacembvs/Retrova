#!/usr/bin/env bash
# Construit StikJIT.framework (MPL-2.0) : activation du JIT dans l'appareil lui-même (idevice), utilisé
# par l'extension d'aide RetrovaJIT.appex. Version figée pour des builds reproductibles.
set -euo pipefail

STIKJIT_REPO="https://github.com/StikDebug/StikJIT.git"
STIKJIT_COMMIT="a9ccad90c7a8cb547f77ff338890e6633a65ac43"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/build/stikjit"
OUT="$ROOT/Vendor/StikJIT.framework"

rm -rf "$WORK" "$OUT"
mkdir -p "$WORK" "$ROOT/Vendor"
git -C "$WORK" init -q
git -C "$WORK" remote add origin "$STIKJIT_REPO"
git -C "$WORK" fetch -q --depth 1 origin "$STIKJIT_COMMIT"
git -C "$WORK" checkout -q FETCH_HEAD

# Adresses complètes. StikJIT écrivait l'adresse des pages à préparer sur 9 chiffres hexadécimaux (36 bits) : une zone
# placée au-dessus de 64 Go était donc « préparée » à une fausse adresse basse, en écrasant la mémoire de Rétrova
# (PS Vita figée le 27 déc., builds 290 à 295 ; mode lent PS2 du 6 déc.). 10 chiffres couvrent toutes les adresses d'iOS.
python3 - "$WORK/Sources/ScriptRunner.swift" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8").read()
def swap(old, new):
    global text
    if text.count(old) != 1: sys.exit("ScriptRunner.swift : texte attendu introuvable : " + old)
    text = text.replace(old, new)
swap("jitPageCommandLength = 19", "jitPageCommandLength = 20")
swap("for nibble in 0..<9 {", "for nibble in 0..<10 {")
swap("UInt64((8 - nibble) * 4)", "UInt64((9 - nibble) * 4)")
swap("hashIndex: start + 16)", "hashIndex: start + 17)")
for index in range(16, 10, -1):
    swap(f"buffer[start + {index}] =", f"buffer[start + {index + 1}] =")
open(path, "w", encoding="utf-8").write(text)
print("StikJIT : adresses complètes")
PY

cd "$WORK"
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate
xcodebuild archive -project StikJIT.xcodeproj -scheme StikJIT -destination 'generic/platform=iOS' \
  -archivePath "$WORK/build/StikJIT" \
  BUILD_LIBRARY_FOR_DISTRIBUTION=YES SKIP_INSTALL=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" | tail -n 60

cp -R "$WORK/build/StikJIT.xcarchive/Products/Library/Frameworks/StikJIT.framework" "$OUT"
test -f "$OUT/StikJIT"
ls "$OUT/Modules/StikJIT.swiftmodule" >/dev/null
echo "StikJIT.framework prêt ($(du -sh "$OUT" | cut -f1))"
