#!/bin/bash
# Build build/Arbo.app
set -euo pipefail
cd "$(dirname "$0")"
# --sandbox: build/Arbo-sandbox.app, a test of the App Store security rules.
case "$*" in
    "") OUT=build/Arbo.app ;;
    --sandbox) OUT=build/Arbo-sandbox.app ;;
    *) echo "usage: ./build.sh [--sandbox]" >&2; exit 2 ;;
esac
mkdir -p "$OUT/Contents/MacOS"
swiftc -O -swift-version 5 -module-cache-path "${TMPDIR:-/tmp}/arbo-modcache" Sources/*.swift -o "$OUT/Contents/MacOS/Arbo"
cp Info.plist "$OUT/Contents/Info.plist"
if [[ "${1:-}" == --sandbox ]]; then
    # Its own identifier: the settings and the saved index stay apart from the normal app.
    plutil -replace CFBundleIdentifier -string io.github.standousset.arbo.sandbox "$OUT/Contents/Info.plist"
    cat > build/sandbox.entitlements <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.files.user-selected.read-only</key><true/>
    <key>com.apple.security.files.bookmarks.app-scope</key><true/>
    <key>com.apple.security.network.client</key><true/>
</dict>
</plist>
EOF
    codesign --force --sign - --entitlements build/sandbox.entitlements "$OUT"
else
    codesign --force --sign - "$OUT"
fi
echo "Built $OUT"
