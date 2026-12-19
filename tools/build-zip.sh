#!/usr/bin/env bash
# build-zip.sh VERSION   Builds dist/HyperGSM-VERSION.zip, the flashable module. Used by CI and by tests/run.sh.
# Everything in the repo goes in except development files, so a new script can never be forgotten.
set -euo pipefail
VERSION=${1:?usage: build-zip.sh VERSION}
cd "$(dirname "$0")/.."
mkdir -p dist
ZIP="dist/HyperGSM-${VERSION}.zip"
rm -f "$ZIP"
zip -r -X -q "$ZIP" . -x '.git/*' '.github/*' 'tests/*' 'assets/*' 'dist/*' '.gitignore' '*.tmp' '*.bak' '*.apk' 'mtg-report/*'
unzip -tq "$ZIP" >/dev/null
echo "$ZIP"
