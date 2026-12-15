#!/bin/bash
# Baut dist/Digitales Haushaltsbuch.app zum Doppelklicken (ad-hoc signiert,
# mit Sparkle.framework für die Update-Prüfung).
#
# Aufruf: scripts/make-app.sh [version]
#   Ohne Argument wird die Version aus der Datei „VERSION“ übernommen.
#   CFBundleVersion (von Sparkle für den Versionsvergleich genutzt) ist die
#   Git-Commit-Nummer und wächst automatisch mit jedem Commit.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-$(cat VERSION)}"
BUILD_NUM="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

# Öffentlicher Ed25519-Schlüssel: Sparkle prüft damit die Signatur der Updates.
# Der zugehörige private Schlüssel liegt im Schlüsselbund dieses Macs (und wird
# für GitHub Actions als Secret gebraucht) – niemals hier einchecken!
SPARKLE_PUBLIC_KEY="aQuj2y+ifwhhecXX6gJQK2lDZBZ9GhAzWxCb93f6ORU="
# Feed mit den Update-Informationen (wird per GitHub Actions veröffentlicht).
SPARKLE_FEED_URL="https://j-debe.github.io/digitales-haushaltsbuch_2/appcast.xml"

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
# Neuer SwiftPM benennt die Executable nach dem Target-Namen, ältere nach dem
# Produkt-Namen – beide Fälle abdecken.
BIN="$BIN_DIR/HaushaltsbuchApp"
[ -f "$BIN" ] || BIN="$BIN_DIR/Haushaltsbuch"
# Schutz gegen veraltete Kopien: die Datei muss Sparkle verlinken.
if ! otool -L "$BIN" | grep -q "Sparkle.framework"; then
    echo "Fehler: $BIN verlinkt Sparkle nicht (veralteter Build?). Bitte 'rm -rf .build' und erneut ausführen." >&2
    exit 1
fi
APP="dist/Digitales Haushaltsbuch.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/Haushaltsbuch"

# Sparkle.framework unverändert einbetten: es bringt schon eine Signatur mit,
# ditto erhält Symlinks und Ausführungsrechte.
SPARKLE_FW=".build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [ ! -d "$SPARKLE_FW" ]; then
    echo "Sparkle.framework nicht gefunden – bitte zuerst im Projektordner 'swift package resolve' ausführen." >&2
    exit 1
fi
ditto "$SPARKLE_FW" "$APP/Contents/Frameworks/Sparkle.framework"
codesign --verify --deep "$APP/Contents/Frameworks/Sparkle.framework"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Haushaltsbuch</string>
  <key>CFBundleIdentifier</key><string>local.haushaltsbuch</string>
  <key>CFBundleName</key><string>Digitales Haushaltsbuch</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUM}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>SUFeedURL</key><string>${SPARKLE_FEED_URL}</string>
  <key>SUPublicEDKey</key><string>${SPARKLE_PUBLIC_KEY}</string>
  <key>SURequireSignedFeed</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireFeedBundleIdentifier</key><true/>
</dict></plist>
PLIST

# Nur die App selbst ad-hoc signieren (FREE, ohne Apple-Account); das Framework
# behält seine eigene Signatur. Ohne diese Signatur könnte Sparkle unter
# neueren macOS-Versionen stoßen.
codesign --force --sign - "$APP"

# Zip zum Verteilen: nur die App im Archiv (App Translocation vermeiden),
# ditto erhält Symlinks und Attribute.
ZIP="dist/Digitales-Haushaltsbuch-${VERSION}.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
echo "Fertig: $APP (Version ${VERSION}, Build ${BUILD_NUM}) und $ZIP"