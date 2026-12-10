#!/bin/bash
# Build ~/Dev/ls-app/build/Arbo.app
set -euo pipefail
cd "$(dirname "$0")"
OUT=build/Arbo.app
mkdir -p "$OUT/Contents/MacOS"
swiftc -O -swift-version 5 -module-cache-path "${TMPDIR:-/tmp}/ls-modcache" Sources/*.swift -o "$OUT/Contents/MacOS/ls"
cp Info.plist "$OUT/Contents/Info.plist"
codesign --force --sign - "$OUT"
echo "Built $OUT"
