# Datenbank – Vertrag für die App und für andere Tools

Datei: `~/Library/Application Support/DigitalesHaushaltsbuch/haushaltsbuch.sqlite` (SQLite, WAL-Modus).
Wer von außen Daten liest oder schreibt, hält sich an dieses Dokument.

## Tabellen

| Tabelle | Inhalt |
|---|---|
| `categories` | `id`, `name`, `type` (`income`/`expense`), `is_active`; eindeutig je (`name`,`type`) |
| `transactions` | `id`, `date` (`YYYY-MM-DD`), `amount_cents` (> 0), `type`, `category_id`, `description`, `person` („Wer?“, optional, Standard `''`), `created_at`, `updated_at`, `deleted_at` (Papierkorb) |
| `category_rules` | Stichwort → Kategorie für die automatische Zuordnung |
| `budgets` | je (`category_id`, `year`, `month`) ein Betrag in Cent (≥ 0) |
| `settings`, `schema_migrations` | Einstellungen, Versionsstand des Schemas |
| **View `v_effective`** | wirksame Buchungen: ohne Papierkorb, mit `effective_cents`. **Alle Statistiken lesen diese View.** |

Konventionen: Geld = ganze Cent. Die Richtung steckt in `type`, `amount_cents` ist immer positiv. Datum = Text `YYYY-MM-DD`. Zeiträume als `date >= start AND date < ende`.

## Schutz, den die Datenbank selbst bietet

Gilt auch dann, wenn ein anderes Programm hineinschreibt und Fremdschlüssel **nicht** eingeschaltet hat (per Trigger und CHECK):

| Verhindert | Durch |
|---|---|
| Betrag ≤ 0 | CHECK |
| ungültiges Datum („gestern“, 30.02., Monat 13) | CHECK |
| Buchung auf nicht vorhandener Kategorie oder Ausgabe auf einer Einnahmen-Kategorie | Trigger |
| Löschen einer Kategorie, die Buchungen oder Budgets hat | Trigger |
| Ändern der Art einer benutzten Kategorie | Trigger |
| Budget mit Monat außerhalb 1–12 oder negativem Betrag | CHECK |

## Daten von anderen Tools

Drei Wege, vom sichersten zum direktesten.

1. **Importer in der App** (gebaut, „Hilfe ▸ Datenbank importieren“): vereinigt eine andere
   Haushaltsbuch-Datei in die aktuelle Datenbank. Details und Garantien in Docs/HBStore.md
   („Import einer bestehenden Datenbank“): das Original bleibt unverändert, vorher entsteht ein
   Backup, identische Buchungen werden übersprungen.
2. **Eigenes Skript**: direkt in `transactions` schreiben, mit `PRAGMA foreign_keys = ON`, in einer Transaktion. Die Regeln oben schützen vor Fehlern, aber Duplikate erkennt die Datenbank noch nicht (siehe unten).
3. **Nur lesen** (Auswertungen in anderen Programmen): jederzeit möglich, auch während die App läuft.

Vor größeren Schreibaktionen: Backup (`VACUUM INTO 'datei.sqlite'` oder Knopf in der App).
Der Ort der Datenbank lässt sich in der App ändern („Hilfe ▸ Datenort ändern …“, siehe Docs/HBStore.md).

## Änderungsregeln

- Schema nur über neue Migrationen in `Sources/HBStore/Migrations.swift`. Alte Migrationen nie ändern.
- Nach jeder Migrationsänderung: `python3 Tools/verify_sql.py`.
- Ein Update einer benutzten Datenbank legt automatisch `backups/vor-update-….sqlite` an.

## Geplante Erweiterungen (vorbereitet, noch nicht gebaut)

**Erstattungen** („Ausgaben als Kinder einer Einnahme“, damit Gehalt und Ausgaben nur das tatsächlich Verdiente/Ausgegebene zeigen):
neue Tabelle `transaction_offsets(expense_id, income_id, amount_cents)` mit Schutz-Triggern (Ausgabe/Einnahme, Summe nie größer als der Betrag),
und die View `v_effective` zieht die verknüpften Beträge ab. Weil alle Statistiken schon `v_effective` lesen, ändert sich sonst nichts.
Im Prototyp erprobt: Gesamtsaldo bleibt unverändert, nur die Aufteilung Einnahmen/Ausgaben wird bereinigt.

**Duplikatschutz für Importe:** Der App-Importer überspringt derzeit nur *exakt gleiche* Buchungen
(heuristisch). Spalten `source` und `external_id` mit eindeutigem Index, optional `import_batch_id`
zum Zurücknehmen eines Imports, wären die genauere Lösung.

**Auswertung pro Person:** Die Spalte `person` („Wer?“) liegt seit Migration 5 in `transactions`; ein Bericht „Ausgaben je Person“ braucht dann nur noch Abfrage- und Anzeige-Code.

**Konten:** Tabelle `accounts` und nullable Spalte `account_id` in `transactions`.

Jede dieser Erweiterungen ist eine neue Migration; bestehende Daten bleiben unberührt.
