#!/bin/zsh
# Builds Relay.app with the Command Line Tools (no Xcode needed).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Relay

APP=build/Relay.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Relay "$APP/Contents/MacOS/Relay"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Dashboards "$APP/Contents/Resources/Dashboards"

# Sign with the self-signed "Relay Developer" certificate when it exists (Keychain
# Access > Certificate Assistant > Create a Certificate, type Code Signing). macOS
# then keeps Screen Recording and Camera permission across rebuilds. Without it the
# app is signed ad hoc and permission must be re-granted after each rebuild.
IDENTITY="Relay Developer"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" --identifier edu.cse518.relay "$APP"
else
  echo "Certificate \"$IDENTITY\" not found; signing ad hoc."
  codesign --force --sign - --identifier edu.cse518.relay "$APP"
fi

echo "Built $APP"
