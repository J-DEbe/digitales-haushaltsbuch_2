# Updates

Die App aktualisiert sich selbst (Sparkle). Diese Datei ist für den Entwickler:
Releases bauen, Updates absichern, Fehler suchen. Die Anleitung für den Nutzer
(Einmalige Installation, Update-Verhalten) steht in [INSTALLATION.md](INSTALLATION.md).

## Für den Nutzer (Einmalige Einrichtung)

Dem Nutzer wird **eine Zeile** mitgegeben (komplette Anleitung für den Nutzer:
[INSTALLATION.md](INSTALLATION.md)):

```bash
curl -fsSL https://raw.githubusercontent.com/J-DEbe/digitales-haushaltsbuch_2/main/scripts/install-latest.sh | bash
```

Das Skript lädt die neueste Version aus den GitHub-Releases und legt sie unter
`/Applications/Digitales Haushaltsbuch.app` ab. **Danach ist nichts weiter zu tun.**
(Alternative: die Datei `scripts/install-latest.sh` aus dem Repo kopieren und
`bash install-latest.sh` ausführen.)

Warum per Skript und nicht als Browser-Download? Browser-Dateien bekommen das
Quarantäne-Attribut, dann fragt Gatekeeper beim ersten Start unhöflich nach.
Per `curl` geladene Dateien sind davon nicht betroffen.

## Danach: Updates laufen von selbst

- Die App prüft im Hintergrund **alle 24 Stunden**, ob es eine neue Version gibt.
- Findet sie eine, erscheint ein Fenster mit der Änderungshistorie —
  **„Installieren“** klicken, die App startet danach neu.
- Die Datenbank (`~/Library/Application Support/DigitalesHaushaltsbuch/`) bleibt
  bei jedem Update unberührt (dazu Backups im Ordner `backups/` daneben).
- Jederzeit möglich: Menü „Digitales Haushaltsbuch ▸ Nach Updates suchen …“.
- Falls einmal etwas schiefgeht: dieselbe eine Zeile von oben erneut ausführen —
  sie ersetzt die App, ohne die Daten anzutasten.
- Beim ersten Update kann macOS einmalig nach „App-Verwaltung“-Zugriff fragen —
  mit **Erlauben** bestätigen.

## Für den Entwickler: ein Release bauen

1. `VERSION` auf die neue Version setzen (Format `MAJOR.MINOR.PATCH`).
2. Alles committen und pushen.
3. Signierten Tag setzen und pushen. **Der Tag muss auf dem Commit liegen,
   dessen `VERSION`-Datei zur Tag-Version passt** (der Workflow prüft das):

   ```bash
   git tag -a v1.1.0 -m "Version 1.1.0"
   git push origin main v1.1.0
   ```

4. Der Workflow „Release“ erledigt den Rest: Tests → App bauen → Appcast
   erzeugen und signieren → GitHub-Release anlegen (inkl. Delta-Dateien) →
   Appcast über GitHub Pages veröffentlichen.

### Voraussetzungen

- **Self-hosted Runner** (`~/actions-runner`, Labels `self-hosted, macOS, ARM64`):
  der Build läuft auf dem Mac des Entwicklers, nicht bei GitHub. Hosted macOS-arm64-Runner
  sind seit Ende 2026 global überlastet (Jobs werden nach 15 Minuten ohne Runner
  abgebrochen). Der Runner braucht: **den Mac des Entwicklers an und
  angemeldet**. Kein Lid schließen während eines Releases.
- **GitHub-Secret `SPARKLE_ED_PRIVATE_KEY`**: der private Ed25519-Schlüssel.
  Der öffentliche Schlüssel ist in `scripts/make-app.sh` hinterlegt und landet als
  `SUPublicEDKey` in der Info.plist der App.
- Der private Schlüssel war **niemals im Repository** und darf es auch nie
  werden. Sein Backup liegt im Passwortmanager. Geht er verloren, können
  bestehende Installationen keine Updates mehr prüfen (der öffentliche
  Schlüssel steckt ja in jeder installierten App) — dann wäre ein manuelles
  Reinstallieren der einzige Weg.

### Kritisch, nicht ändern ohne Grund

- **Bundle-ID `local.haushaltsbuch`** — Sparkle vergleicht sie bei jedem Update;
  eine Änderung bricht jedes bestehende Update-Abkommen.
- **`SUPublicEDKey` / `SUFeedURL`** in `scripts/make-app.sh` — nur zusammen ändern.
- **Appcast nie per Hand bearbeiten** — jede Änderung bricht die Signatur.
- Feed-URL: `https://j-debe.github.io/digitales-haushaltsbuch_2/appcast.xml`

### Versionsschema

- `VERSION` = angezeigte Version (`CFBundleShortVersionString`), z. B. `1.1.0`.
- `CFBundleVersion` = Anzahl der Git-Commits — wächst automatisch, das ist die
  Zahl, die Sparkle vergleicht. Höher ist sie bei jedem Release garantiert,
  denn das Versions-Hochzählen selbst ist ein neuer Commit.

## Wie die Updates abgesichert sind

- `SURequireSignedFeed` — nur signierte Appcasts werden akzeptiert.
- `SUVerifyUpdateBeforeExtraction` — das Zip wird vor dem Auspacken gegen die
  Ed25519-Signatur geprüft.
- `SURequireFeedBundleIdentifier` — der Feed muss die richtige Bundle-ID nennen.
- Signiert wird in der CI mit `generate_appcast --ed-key-file -` (Schlüssel aus
  dem GitHub-Secret per stdin).
- Die App selbst ist **weder signiert noch notarisert** (kein Entwicklerkonto) —
  deshalb die Quarantäne-Regel oben.

## Fehlerbehebung

- **Update erscheint nicht:** Prüfen mit `defaults read local.haushaltsbuch SULastCheckTime`.
  Erzwingen: `defaults delete local.haushaltsbuch SULastCheckTime`, App neu starten.
  Oder Menü „Nach Updates suchen …“.
- **Appcast prüfen:** `curl -fsSL https://j-debe.github.io/digitales-haushaltsbuch_2/appcast.xml`
  — jeder Eintrag muss `<sparkle:edSignature>` enthalten.
- **Delta-Updates:** Der Feed verweist auf `.delta`-Dateien (kleinere Downloads);
  sie werden vom Workflow als zusätzliche Release-Dateien hochgeladen. Schlägt ein
  Delta fehl, lädt Sparkle automatisch das komplette Zip nach.
- **Release-Job findet keinen Runner:** Runner-Status prüfen mit
  `gh api repos/J-DEbe/digitales-haushaltsbuch_2/actions/runners` oder
  `cd ~/actions-runner && ./svc.sh status`; bei Bedarf `./svc.sh start`.