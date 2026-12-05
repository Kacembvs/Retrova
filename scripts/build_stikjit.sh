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
