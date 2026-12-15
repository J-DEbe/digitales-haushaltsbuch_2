#!/bin/bash
# Installiert (oder aktualisiert) die neueste Version auf diesem Mac.
#
# Für die EINMALIGE Einrichtung bestimmt (erster Rechner). Danach erledigt
# die App ihre Updates selbst (Sparkle, Hintergrund-Prüfung alle 24 h).
#
# Warum curl und kein Browser-Download? Browser-Downloads bekommen das
# Quarantäne-Attribut -> Gatekeeper-Frage beim ersten Start. Mit curl
# heruntergeladene Dateien sind davon nicht betroffen: kein Prompt nötig.
#
# Aufruf (z. B. einmalig auf dem eigenen Mac, Datei danach der Nutzerin geben):
#   bash scripts/install-latest.sh
set -euo pipefail

REPO="J-DEbe/digitales-haushaltsbuch_2"
APP_NAME="Digitales Haushaltsbuch"
DEST="/Applications/$APP_NAME.app"

# Läuft die App schon? Erst beenden, sonst wird eine laufende App ersetzt.
if pgrep -f "$DEST/Contents/MacOS/" >/dev/null 2>&1; then
    echo "Bitte beende die App zuerst (Cmd+Q), dann erneut ausführen." >&2
    exit 1
fi

echo "Neueste Version wird gesucht …"
json="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest")"
# Ohne python3-Abhängigkeiten direkt aus dem JSON ziehen (grep/sed;
# grep -E, damit "+" als „eins oder mehr" gilt — BSD-grep ohne -E nimmt
# ein nacktes "+" wörtlich):
tag="$(printf '%s' "$json" | grep -m1 '"tag_name"' | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/')"
zip_url="$(printf '%s' "$json" | grep -m1 -E '"browser_download_url": *"[^"]+\.zip"' | sed -E 's/.*"(https:[^"]+)".*/\1/')"

if [ -z "$tag" ] || [ -z "$zip_url" ]; then
    echo "Konnte das neueste Release nicht finden (HTTP-Fehler oder keine Assets?)." >&2
    exit 1
fi

echo "Lade $tag …"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/app.zip" "$zip_url"

# Entpacken (ditto erhält Symlinks und Attributes; das Zip enthält nur die App).
ditto -x -k "$tmp/app.zip" "$tmp/"
if [ ! -d "$tmp/$APP_NAME.app" ]; then
    echo "Unerwartetes Archiv: $tmp/$APP_NAME.app fehlt." >&2
    exit 1
fi

# Alte Version ersetzen. Die Datenbank liegt unter
# ~/Library/Application Support/DigitalesHaushaltsbuch/ und wird von einem
# Update niemals berührt (Sicherungen macht die App ohnehin vor Migrationen).
rm -rf "$DEST"
ditto "$tmp/$APP_NAME.app" "$DEST"

echo "Fertig: $DEST ($tag)"
# ${APP_NAME} in geschweiften Klammern: ohne die Klammern würde macOS-Bash
# das direkt folgende Steuerzeichen (U+201C) als Teil des Variablennamens
# werten -> "unbound variable" unter set -u.
echo "Die App findet man im Launchpad unter „${APP_NAME}“."