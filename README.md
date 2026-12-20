# Digitales Haushaltsbuch (SwiftUI)

Lokales Haushaltsbuch für den Mac. Einnahmen und Ausgaben erfassen, nach Monat/Jahr auswerten,
pro Jahr nur die ausgewählten Kategorien budgetieren (Übertrag je Monat nach den Regeln des
jeweiligen Budgets einstellbar, Überzüge lassen sich mit einem Fenster ausgleichen – verteilt,
Jahresbudget erhöhen oder manuell; jedes Jahr separat ansehbar, historische Budgets jederzeit
nachtragbar). Die Jahresansicht zeigt je Budget einen Fortschrittsbalken mit tagesgenauer Soll-Marke
(gebraucht | Soll – folgt der monatlichen Verteilung und dem heutigen Tag, grün unter bzw. rot über der Linie).
In „Buchungen" steht der Monats-Budget-Fortschritt der gewählten Monate als Panel rechts
neben der Tabelle (grün unter dem Budget, rot darüber; ein-/ausblendbar). Die Auswertungen zeigen jeden konfigurierbaren Tab als Tabelle oder als Liniendiagramm
(Monatsverlauf oder alle Jahre, jeweils mit Prognose bis Jahresende bzw. ins nächste Jahr).
Buchungen können auch in Fremdwährungen (z. B. USD) mit eigenem
Wechselkurs erfasst werden – alle Statistiken bleiben in Euro. Alles liegt in einer SQLite-Datei
auf Ihrem Mac, ohne Cloud und ohne Fremdbibliotheken.

## Starten (macOS 14 oder neuer, Xcode oder Command Line Tools)

```bash
# im Projektordner (dieses Repository)
swift test                  # Tests (Core + Store)
swift run HaushaltsbuchApp  # App starten (Entwurfs-Build, ohne .app-Paket)
scripts/make-app.sh         # optional: erzeugt dist/Digitales Haushaltsbuch.app zum Doppelklicken
```

Alternativ in Xcode: `File ▸ Open…` und die Datei `Package.swift` wählen, Scheme „HaushaltsbuchApp“ starten.
Python-Entwickler: `python3 Tools/verify_sql.py` prüft das Datenbank-SQL gegen echtes SQLite (ohne Swift).

## Aufbau in einem Bild

```
 App (SwiftUI-Ansichten)  ──►  HBStore (SQLite)  ──►  HBCore (Modelle, Regeln, Schnittstellen)
 Sources/App                   Sources/HBStore         Sources/HBCore
```

Abhängigkeiten zeigen nur nach unten. HBCore kennt weder SQLite noch SwiftUI.

| Teil | Aufgabe | Dokumentation |
|---|---|---|
| HBCore | Geld, Datum, Fachregeln, Budgetrechnung, Schnittstellen | [Docs/HBCore.md](Docs/HBCore.md) |
| HBStore | SQLite, Migrationen, Backups | [Docs/HBStore.md](Docs/HBStore.md) |
| App | Fenster, Ansichten, Verdrahtung | [Docs/App.md](Docs/App.md) |
| Datenbank | Tabellen, Schutzregeln, **für andere Tools** | [Docs/DATABASE.md](Docs/DATABASE.md) |

## So bleibt es einfach (Regeln)

1. **Eine Regel hat genau einen Ort.** Fachregeln (Pflichtfelder, Übertrag, Kategorisierung) stehen in HBCore-Services, SQL steht in HBStore, Darstellung in der App. Kein SQL in Ansichten, keine Rechenlogik in Ansichten.
2. **Geld ist `Int` in Cent**, Tage sind `CalendarDate`, nie `Date`/`Double`.
3. **Statistiken lesen nur die View `v_effective`**, nie die Tabelle `transactions` direkt. So gilt eine spätere Änderung (z. B. Erstattungen) überall automatisch.
4. **Datenbankänderung = neue Migration** am Ende von `Migrations.all`. Alte Migrationen nie ändern.
5. **Neue Ansicht = neuer Ordner in `App/Features/`** plus ein `case` in `AppSection`.
6. **Jede neue Fachregel bekommt einen Test**, zuerst in HBCore, wenn sie ohne Datenbank prüfbar ist.
7. **Löschen heißt Papierkorb; Kategorien werden deaktiviert oder gelöscht.** Buchungen landen im Papierkorb (wiederherstellbar). Kategorien können deaktiviert oder endgültig gelöscht werden – dabei werden Buchungen und Budgets auf eine Zielkategorie umgebucht (gleiche Monatsbudgets werden addiert), die Datenbank schützt vor ungewolltem Datenverlust.
8. **Keine Abhängigkeiten ohne guten Grund.** Bisher eine Ausnahme: **Sparkle** für automatische Updates. Der gute Grund: die App soll sich ohne Terminal und ohne Entwicklerkonto selbst aktualisieren lassen (Details: [Docs/UPDATES.md](Docs/UPDATES.md)). Import/Export-Werkzeuge kommen später als eigene Bausteine (siehe Docs/DATABASE.md, „Daten von anderen Tools“).

## Daten

`~/Library/Application Support/DigitalesHaushaltsbuch/haushaltsbuch.sqlite`, Backups daneben im Ordner `backups/`
(automatisch einmal täglich, vor jedem Update, vor jedem Import und per Knopf „Backup jetzt erstellen“).
**Datenort ändern:** Über „Hilfe ▸ Meine Daten ▸ Datenort ändern …" lässt sich die Datenbank in jeden anderen
Ordner bringen – die App läuft nahtlos weiter. Liegt dort schon eine Datenbank, werden die Daten zusammengeführt.
**Bestehende Daten importieren:** Über „Hilfe ▸ Datenbank importieren" wird eine andere Datei
(ein Backup, die Datenbank eines anderen Macs) in die aktuelle Datenbank
zusammengeführt. Das Original bleibt unverändert (alt ist erlaubt – es wird nur die Kopie aktualisiert),
gleiche Buchungen werden übersprungen, vorher entsteht ein Backup.
**Von vorn beginnen:** Über „Hilfe ▸ Von vorn beginnen ▸ Alles löschen …" werden sämtliche Daten
entfernt (einschließlich Einstellungen). Vorher wird eine Sicherung in einen vom Nutzer gewählten
Ordner gelegt – von dort lässt sie sich jederzeit per Import zurückholen.

## Updates

Die App sucht alle 24 Stunden im Hintergrund nach neuen Versionen und fragt dann zum Installieren
(Menü „Digitales Haushaltsbuch ▸ Nach Updates suchen …“ prüft jederzeit sofort).
Ersteinrichtung auf einem neuen Mac: Anleitung für den Nutzer in
[Docs/INSTALLATION.md](Docs/INSTALLATION.md). Ablauf, Wartung und Fehlerbehebung
für den Entwickler: [Docs/UPDATES.md](Docs/UPDATES.md)

## Noch nicht enthalten

CSV/Excel-Import/-Export, Erstattungen („Kinder“ einer Einnahme), Konten, Einstellungsdialog,
signierte App, automatischer Wechselkurs-Abruf (Kurse werden aktuell im Buchungs-Dialog eingegeben).
Eine bestehende Datenbank Datei importieren ist möglich (siehe „Daten“ oben).
Für Erstattungen und Konten ist die Datenbank vorbereitet (siehe Docs/DATABASE.md, „Geplante Erweiterungen“).
