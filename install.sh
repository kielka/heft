#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

ID="pl.local.Heft"
APP="/Applications/Heft.app"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Swift compilator missing. Run: xcode-select --install, then ./install.sh one again"
    exit 1
fi

NEW="$TMP/Heft.app"
mkdir -p "$NEW/Contents/MacOS"
xcrun swiftc -O -swift-version 5 Heft.swift -o "$NEW/Contents/MacOS/Heft"

# Ikona
mkdir -p "$NEW/Contents/Resources"
xcrun swift Icon.swift "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o "$NEW/Contents/Resources/AppIcon.icns"

cat > "$NEW/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleName</key><string>Heft</string>
    <key>CFBundleExecutable</key><string>Heft</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>11.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

codesign --force --sign - "$NEW"

pkill -x Heft 2>/dev/null || true
tccutil reset Accessibility "$ID" >/dev/null 2>&1 || true
rm -rf "$APP"
mv "$NEW" "$APP"

open "$APP"
echo "Enable Heft in System Settings > Privacy & Security > Accessibility"