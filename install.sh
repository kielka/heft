#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

ID="pl.local.Heft"
APP="/Applications/Heft.app"
TMP="$(mktemp -d)"

# The signing certificate lives in its own keychain, outside of your login keychain
SIGN="$HOME/Library/Application Support/Heft"
KEYCHAIN="$SIGN/signing.keychain-db"
CERT="Heft Local Signing"

KEYCHAINS=()
while IFS= read -r line; do
    [ "$line" = "$KEYCHAIN" ] || KEYCHAINS+=("$line")
done < <(security list-keychains -d user | sed 's/^ *"//; s/"$//')

cleanup() {
    # put the keychain search list back the way it was
    [ ${#KEYCHAINS[@]} -eq 0 ] || security list-keychains -d user -s "${KEYCHAINS[@]}"
    rm -rf "$TMP"
}
trap cleanup EXIT

certificate_hash() {
    security find-certificate -c "$CERT" -Z "$KEYCHAIN" 2>/dev/null | awk '/^SHA-1 hash:/ {print $3}' || true
}

# Created once. The same certificate every time = macOS keeps the Accessibility permission
create_certificate() {
    echo "Creating a local signing certificate"
    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
    mkdir -p "$SIGN"
    chmod 700 "$SIGN"
    (umask 077; /usr/bin/openssl rand -hex 24 > "$SIGN/password")
    local pass
    pass="$(cat "$SIGN/password")"

    cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $CERT
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 -config "$TMP/cert.cnf" \
        -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
    /usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
        -out "$TMP/cert.p12" -passout "pass:$pass"

    security create-keychain -p "$pass" "$KEYCHAIN"
    security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$pass" -T /usr/bin/codesign >/dev/null
    # lets codesign use the key without asking
    security set-key-partition-list -S apple-tool:,apple: -s -k "$pass" "$KEYCHAIN" >/dev/null
}

# what macOS uses to tell if it is still the same app
signature() {
    codesign -d -r- "$1" 2>/dev/null | grep 'designated' || true
}

if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Swift compilator missing. Run: xcode-select --install, then ./install.sh one again"
    exit 1
fi

NEW="$TMP/Heft.app"
mkdir -p "$NEW/Contents/MacOS"
xcrun swiftc -O -wmo -swift-version 5 src/*.swift -o "$NEW/Contents/MacOS/Heft"

# Ikona
mkdir -p "$NEW/Contents/Resources"
xcrun swift assets/Icon.swift "$TMP/AppIcon.iconset"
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
    <key>CFBundleShortVersionString</key><string>1.3.0</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>LSMinimumSystemVersion</key><string>11.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

if [ ! -f "$SIGN/password" ] || [ -z "$(certificate_hash)" ]; then create_certificate; fi
security unlock-keychain -p "$(cat "$SIGN/password")" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN" # no auto-lock
# codesign only looks in keychains from the search list
security list-keychains -d user -s ${KEYCHAINS[@]+"${KEYCHAINS[@]}"} "$KEYCHAIN"
codesign --force --keychain "$KEYCHAIN" --sign "$(certificate_hash)" "$NEW"

SAME=no
if [ -d "$APP" ] && [ "$(signature "$APP")" = "$(signature "$NEW")" ]; then SAME=yes; fi

pkill -x Heft 2>/dev/null || true
while pgrep -x Heft >/dev/null; do sleep 0.1; done
# a permission given to a different signature does not work anymore, so clear it
if [ "$SAME" = no ]; then tccutil reset Accessibility "$ID" >/dev/null 2>&1 || true; fi
rm -rf "$APP"
mv "$NEW" "$APP"

open "$APP"
if [ "$SAME" = yes ]; then
    echo "Heft updated"
else
    echo "Enable Heft in System Settings > Privacy & Security > Accessibility"
fi
