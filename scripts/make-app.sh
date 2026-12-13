#!/bin/bash
# Baut dist/Digitales Haushaltsbuch.app zum Doppelklicken (unsigniert, für den eigenen Mac).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Haushaltsbuch"
APP="dist/Digitales Haushaltsbuch.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Haushaltsbuch"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Haushaltsbuch</string>
  <key>CFBundleIdentifier</key><string>local.haushaltsbuch</string>
  <key>CFBundleName</key><string>Digitales Haushaltsbuch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
echo "Fertig: $APP"
