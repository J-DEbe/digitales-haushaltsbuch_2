# HBStore – SQLite, Migrationen, Backups

Setzt die Repository-Protokolle aus HBCore mit SQLite um. Nutzt das System-SQLite (`import SQLite3`), keine Fremdbibliothek.

## Dateien

| Datei | Aufgabe |
|---|---|
| `DatabaseManager.swift` | **Einziger Einstieg.** Öffnet, migriert, Backups, liefert die Repositories |
| `DatabaseImporter.swift` | Import: eine andere Datei in die aktuelle Datenbank zusammenführen |
| `DatabaseRelocation.swift` | Umzug: Datenbank in einen anderen Ordner bringen (ggf. mit Zusammenführung) |
| `SQLiteDatabase.swift` | Dünner Wrapper um die C-Schnittstelle: `exec`, `run`, `query`, `transaction` |
| `Migrations.swift` | Das Schema als nummerierte Schritte (v1…v6) und der Migrationsläufer |
| `SQLiteLedgerRepository.swift` | Kategorien, Buchungen, Summen, Monatssummen |
| `SQLiteRuleRepository.swift` | Stichwort-Regeln |
| `SQLiteBudgetRepository.swift` | Budgets |

## Schnittstelle nach außen

```swift
let manager = try DatabaseManager.openDefault()          // oder DatabaseManager(databaseURL:)
manager.ledger / .rules / .budgets                        // die Repositories (Protokolle aus HBCore)
try manager.backupNow() -> URL                            // Backup mit Zeitstempel
try manager.backup(to: url)                               // konsistente Kopie, auch im Betrieb
try manager.autoBackupIfNeeded(keep: 14)                  // höchstens eins pro Tag
try manager.resetEverything(backupTo: folder) -> URL      // alles löschen, Sicherung in den gewählten Ordner
try manager.integrityCheck() -> Bool
try manager.importDatabase(from: url) -> DatabaseImportReport
try manager.relocate(to: directory, deleteOriginals:)     // (DatabaseManager, Bericht)
```

## Was beim Öffnen automatisch passiert

1. Schutzeinstellungen: Fremdschlüssel an, WAL-Modus, volle Synchronisation.
2. Fehlende Migrationen werden in je einer Transaktion angewendet (ganz oder gar nicht).
3. Wird eine **bereits benutzte** Datenbank geändert, entsteht vorher `backups/vor-update-….sqlite`.
4. Schlägt ein Update fehl (z. B. kaputte Altdaten), bleibt die Datenbank unverändert und die App zeigt eine Fehlermeldung.

Eine **neue Datenbank startet leer** – es gibt keine Standardkategorien und Standardregeln mehr
(die alten Startdaten aus v1/v2 wurden entfernt; siehe Docs/DATABASE.md „Änderungsregeln").
Kategorien kommen vom Nutzer oder aus `importDatabase(from:)`.

## Import einer bestehenden Datenbank

`importDatabase(from:)` führt eine gewählte Datei in einer Transaktion der aktuellen Datenbank zu:

1. **Das Original wird nie geöffnet oder verändert:** zuerst Kopie in einen temporären Ordner
   (inkl. WAL-Nebendateien), die Kopie wird migriert – so funktionieren auch Dateien im alten
   Schema (1/2) und alte Backups.
2. Vor der Schreibaktion entsteht automatisch `backups/vor-import-….sqlite`.
3. Kategorien werden über den Namen zugeordnet (exakt oder ignoriert die Groß-/Kleinschreibung)
   und sonst neu angelegt; Buchungen kommen als neue Zeilen dazu (inkl. Papierkorb-Status und
   Zeitstempel); Stichwort-Regeln und Budgets werden nur ergänzt, Vorhandenes bleibt.
4. Dubletten: Buchungen, die in **allen** Feldern identisch sind (Datum, Betrag, Art, Kategorie,
   Text, „Wer?“, Währung, Kurs, Papierkorb), werden übersprungen – ein Mehrfach-Import ist ungefährlich.
   (Feinerer Duplikatschutz per `source`/`external_id` ist in Docs/DATABASE.md geplant.)

## Ändern des Datenorts

`relocate(to:deleteOriginals:)` zieht die Datenbank in einen anderen Ordner:

1. **Leerer Zielordner:** konsistente Kopie der Datenbank (inkl. Backups) dorthin, dann Öffnen +
   Integritätsprüfung – erst danach gilt der neue Ort. Das Original bleibt liegen, außer
   `deleteOriginals` ist true (dann werden Datei, WAL-/SHM-Nebendateien und Backup-Ordner entfernt).
2. **Belegter Zielordner** (dort liegt schon `haushaltsbuch.sqlite`): die Zieldatenbank wird als
   `backups/vor-umzug-….sqlite` gesichert und über `importDatabase(from:)` zusammengeführt;
   die zusammengeführte Datenbank liegt danach am Ziel.
3. Der gewählte Ordner wird in `UserDefaults` (`dataDirectory`) gespeichert. Vorrang bei
   `defaultDirectory()`: Umgebungsvariable `HAUSHALTSBUCH_DATA_DIR` → gespeicherter Ordner →
   Standardort in Application Support.

Die App bekommt den geprüften `DatabaseManager` zurück und arbeitet nahtlos weiter (kein Neustart).

## Von vorn beginnen (alles löschen)

`resetEverything(backupTo:)` bringt die App auf den leeren Startzustand einer frischen
Installation – in diesem Schritt:

1. **Sicherung zuerst:** konsistente Kopie als `vor-dem-Neustart-….sqlite` in dem vom Nutzer
   gewählten Ordner. Die App liest in diesem Ordner nie selbst und löscht dort nie automatisch;
   zurückholen lässt sich die Datei jederzeit per `importDatabase(from:)`.
2. **Dann in einer Transaktion löschen** (Reihenfolge wegen der Fremdschlüssel): Budgets →
   Buchungen → Kategorien (Stichwort-Regeln verschwinden per `ON DELETE CASCADE`) →
   Einstellungen (zurück auf die Startwerte `currency='EUR'`, `fiscal_year_start_month='1'`).

Schlägt ein Schritt fehl, bleibt alles unverändert (eine Transaktion, ganz oder gar nicht;
die Sicherung darf vorher entstehen und einfach weiter existieren).

## Regeln

- SQL steht nur hier. Keine Fachregeln in Repositories.
- **Statistiken lesen `v_effective`**, nie `transactions`. Die View rechnet alle Beträge über den je
  Buchung gespeicherten Wechselkurs (`rate_ppm`, Migration 6) in Euro um.
- Parameter immer als `?` übergeben, nie in den SQL-Text einbauen (Ausnahme: der Dateipfad bei `VACUUM INTO`, dort maskiert).
- Neue Tabelle oder Spalte: neue Migration am Ende von `Migrations.all`. Danach `python3 Tools/verify_sql.py`.
- Die Verbindung ist nicht thread-sicher und wird auf dem Main-Thread benutzt (die Datenmengen sind klein: Abfragen dauern Millisekunden).

## Erweitern

Neue Daten (z. B. Konten): Migration → Repository-Protokoll in HBCore ergänzen → Umsetzung hier → `DatabaseManager` um die neue Eigenschaft erweitern.
