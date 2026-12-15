# HBStore – SQLite, Migrationen, Backups

Setzt die Repository-Protokolle aus HBCore mit SQLite um. Nutzt das System-SQLite (`import SQLite3`), keine Fremdbibliothek.

## Dateien

| Datei | Aufgabe |
|---|---|
| `DatabaseManager.swift` | **Einziger Einstieg.** Öffnet, migriert, Backups, liefert die Repositories |
| `SQLiteDatabase.swift` | Dünner Wrapper um die C-Schnittstelle: `exec`, `run`, `query`, `transaction` |
| `Migrations.swift` | Das Schema als nummerierte Schritte (v1…v5) und der Migrationsläufer |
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
try manager.integrityCheck() -> Bool
```

## Was beim Öffnen automatisch passiert

1. Schutzeinstellungen: Fremdschlüssel an, WAL-Modus, volle Synchronisation.
2. Fehlende Migrationen werden in je einer Transaktion angewendet (ganz oder gar nicht).
3. Wird eine **bereits benutzte** Datenbank geändert, entsteht vorher `backups/vor-update-….sqlite`.
4. Schlägt ein Update fehl (z. B. kaputte Altdaten), bleibt die Datenbank unverändert und die App zeigt eine Fehlermeldung.

## Regeln

- SQL steht nur hier. Keine Fachregeln in Repositories.
- **Statistiken lesen `v_effective`**, nie `transactions`.
- Parameter immer als `?` übergeben, nie in den SQL-Text einbauen (Ausnahme: der Dateipfad bei `VACUUM INTO`, dort maskiert).
- Neue Tabelle oder Spalte: neue Migration am Ende von `Migrations.all`. Danach `python3 Tools/verify_sql.py`.
- Die Verbindung ist nicht thread-sicher und wird auf dem Main-Thread benutzt (die Datenmengen sind klein: Abfragen dauern Millisekunden).

## Erweitern

Neue Daten (z. B. Konten): Migration → Repository-Protokoll in HBCore ergänzen → Umsetzung hier → `DatabaseManager` um die neue Eigenschaft erweitern.
