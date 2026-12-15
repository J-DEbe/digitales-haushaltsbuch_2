# Installation und Updates

Diese Anleitung ist für **Sie als Nutzer** der App. Die technischen Hintergründe
(Releases, Signierung, Fehlerbehebung) stehen für den Entwickler in
[UPDATES.md](UPDATES.md).

**Voraussetzung:** Ein Mac mit Apple-Prozessor (M1/M2/M3/M4 …) und macOS 14 oder neuer.

## Einmalige Installation

Die App wird **ein einziges Mal** über das Terminal installiert. Danach nimmt
die App alle Updates selbst vor — Sie müssen sich nie wieder kümmern.

1. Öffnen Sie das **Terminal**: Drücken Sie `Cmd` + `Leertaste`, tippen Sie
   `Terminal` ein und drücken Sie `Enter`.
2. Kopieren Sie die folgende Zeile **vollständig**, fügen Sie sie im
   Terminal-Fenster ein (`Cmd` + `V`) und drücken Sie `Enter`:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/J-DEbe/digitales-haushaltsbuch_2/main/scripts/install-latest.sh | bash
   ```

3. Warten Sie, bis im Terminal eine Zeile wie
   **„Fertig: /Applications/Digitales Haushaltsbuch.app“** erscheint.
   Der Download kann je nach Internetverbindung eine Weile dauern — das ist normal.
4. Die App ist installiert. Sie finden sie im **Launchpad** (Taste `F4` oder
   mit drei Fingern über das Trackpad spreizen) oder direkt über Spotlight
   (`Cmd` + `Leertaste`, dann „Digitales Haushaltsbuch“ tippen).

**Wichtig:** Diese Zeile nur **einmal** ausführen. Bewahren Sie diese Anleitung
auf, falls die App später einmal neu installiert werden muss.

## Updates passieren von allein

- Die App prüft **alle 24 Stunden im Hintergrund**, ob es eine neuere Version gibt.
- Wenn ja, erscheint ein Fenster mit einer kurzen Beschreibung der Änderungen.
  Klicken Sie dort auf **„Installieren“** — die App installiert das Update
  selbst und startet danach neu. Mehr ist dafür nicht nötig.
- Wenn macOS einmalig nach der Erlaubnis **„App-Verwaltung“** fragt:
  **Erlauben** klicken. Das ist eine Sicherheitsfrage von macOS, die nur
  einmal vorkommt.
- Prüfen wollen Sie selbst? In der Menüleiste oben links:
  **„Digitales Haushaltsbuch“ ▸ „Nach Updates suchen …“**.

## Ihre Daten bleiben immer erhalten

Bei jedem Update bleiben Ihre Daten (Einnahmen, Ausgaben, Budgets) unberührt.
Zusätzlich sichert die App automatisch **einmal täglich** und **vor jedem
Update** eine Kopie Ihrer Daten. Diese Backups liegen im Ordner `backups/`
neben der Datenbank
(`~/Library/Application Support/DigitalesHaushaltsbuch/`).

## Wenn doch etwas nicht funktioniert

- **Die App startet nicht oder verhält sich seltsam:** Führen Sie die
  Installationszeile von oben erneut aus. Sie ersetzt die App, ohne Ihre
  Daten anzutasten.
- **Ein Update erscheint nicht:** Prüfen Sie es manuell über
  „Nach Updates suchen …“ (siehe oben).
- **Alles andere:** Wenden Sie sich an den Entwickler.