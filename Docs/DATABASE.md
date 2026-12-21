# Datenbank – Vertrag für die App und für andere Tools

Datei: `~/Library/Application Support/DigitalesHaushaltsbuch/haushaltsbuch.sqlite` (SQLite, WAL-Modus).
Wer von außen Daten liest oder schreibt, hält sich an dieses Dokument.

## Tabellen

| Tabelle | Inhalt |
|---|---|
| `categories` | `id`, `name`, `is_active`; Name global eindeutig (`UNIQUE(name COLLATE NOCASE)`). Es gibt keine Art an der Kategorie – Einnahme/Ausgabe steckt nur in der Buchung, eine Kategorie kann beides enthalten (seit Migration 8; gleichnamige Alt-Kategorien wurden beim Update auf die niedrigste ID zusammengelegt) |
| `transactions` | `id`, `date` (`YYYY-MM-DD`), `amount_cents` (> 0), `type`, `category_id`, `description`, `person` („Wer?“, optional, Standard `''`), `currency` (ISO-4217, Standard `'EUR'`), `rate_ppm` (Wechselkurs-Schnappschuss, Standard `1000000`), `created_at`, `updated_at`, `deleted_at` (Papierkorb) |
| `category_rules` | Stichwort → Kategorie für die automatische Zuordnung |
| `budgets` | je (`category_id`, `year`, `month`) ein Betrag in Cent (≥ 0). **Eine Kategorie gilt als budgetiert für ein Jahr, genau wenn für sie (`category_id`, `year`)-Zeilen existieren** – Auswahl der App („Kategorie hinzufügen“/„Übernehmen“ legt Zeilen an, „Entfernen“ löscht sie wieder, andere Jahre bleiben). Zeilen mit `0` sind erlaubt (ausgewählt, aber noch ohne Betrag). |
| `budget_policies` | Übertrags-Regeln je Budget (PK `category_id`, `year`): `carry_unused`, `carry_overspend`, `warn_on_overspend` (0/1). **Fehlende Zeile = Standard-Regeln** (alle drei an, s. HBCore `BudgetPolicy`). Gehört zu `budgets` wie ein Attribut: wird mit den Budgets einer Kategorie-/Jahr-Kombination gesetzt und wieder entfernt. |
| `settings`, `schema_migrations` | Einstellungen, Versionsstand des Schemas. Bekannte `settings`-Schlüssel: `currency`, `fiscal_year_start_month` und `report_tabs` (JSON-Liste der Auswertungs-Tabs: `id`, `name`, `scope` – Kategorie-Auswahl je Tab; verwaltet von der App, nicht editieren) |
| **View `v_effective`** | wirksame Buchungen: ohne Papierkorb, mit `effective_cents` (Betrag in **Euro**, über den je Buchung gespeicherten Kurs umgerechnet). **Alle Statistiken lesen diese View.** |

Konventionen: Geld = ganze Cent. Die Richtung steckt in `type`, `amount_cents` ist immer positiv –
und ist in der Währung der Buchung (`currency`). `rate_ppm` = Euro je 1 Einheit der Fremdwährung ×
1 000 000 (Beispiel: 1 USD = 0,923456 € → `923456`; EUR = immer `1000000`). Die Umrechnung
`effective_cents = (amount_cents * rate_ppm + 500000) / 1000000` (kaufmännisch gerundet) steckt in
`v_effective`; dort ist alles in Euro. Datum = Text `YYYY-MM-DD`. Zeiträume als `date >= start AND date < ende`.

## Schutz, den die Datenbank selbst bietet

Gilt auch dann, wenn ein anderes Programm hineinschreibt und Fremdschlüssel **nicht** eingeschaltet hat (per Trigger und CHECK):

| Verhindert | Durch |
|---|---|
| Betrag ≤ 0 | CHECK |
| ungültiges Datum („gestern“, 30.02., Monat 13) | CHECK |
| Buchung auf nicht vorhandener Kategorie | Trigger |
| Löschen einer Kategorie, die Buchungen, Budgets oder Übertrags-Regeln hat | Trigger |
| Budget mit Monat außerhalb 1–12 oder negativem Betrag | CHECK |
| Übertrags-Regel außerhalb 0/1 oder Jahr außerhalb 1900–9999 | CHECK |
| Währungscode, der kein ISO-4217-Code ist (nur Großbuchstaben, genau 3) | CHECK |
| Wechselkurs außerhalb 1 … 100 000 000 ppm (0,000001 … 100 € je 1 Einheit) | CHECK |

## Kategorien löschen

Die Datenbank lässt das Löschen einer Kategorie nur zu, wenn nichts mehr darauf verweist:
der Trigger lehnt solange Buchungen oder Budgets existieren ab („Kategorie wird noch verwendet“);
Stichwort-Regeln verschwinden automatisch mit der Kategorie (`ON DELETE CASCADE`). Die App
setzt das so um: Vor dem Löschen werden alle Verweise auf eine Zielkategorie umgehängt –
Buchungen (einschließlich Papierkorb) ändern `category_id` und `updated_at`, Monatsbudgets
werden per SQLite-Upsert zu den Budgets der Zielkategorie **addiert** – und erst danach
gelöscht. Übertrags-Regeln (`budget_policies`) wandern mit, sofern die Zielkategorie im
jeweiligen Jahr keine eigenen hat. Externe Werkzeuge sollten dieselbe Reihenfolge einhalten.

## Alles löschen („Von vorn beginnen")

Die App kann sämtliche Daten auf einmal entfernen und startet danach so leer wie eine frische
Installation. Auch hier gilt dieselbe Reihenfolge (Kinder zuerst, wegen der Fremdschlüssel):
`budgets` → `budget_policies` → `transactions` → `categories` (Stichwort-Regeln per `ON DELETE CASCADE`) →
`settings` (zurück auf die Startwerte `currency='EUR'`, `fiscal_year_start_month='1'`).
Alles läuft in einer Transaktion; vorher sichert die App die Datenbank in einen vom Nutzer
gewählten Ordner (`vor-dem-Neustart-….sqlite`), von dem aus sich per Import wiederherstellen lässt.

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
  Einzige Ausnahme (bewusst gesetzt): Die **Startdaten** in v1/v2 – 13 Standardkategorien und
  22 Stichwort-Regeln – wurden entfernt. Das Schema (DDL) von v1/v2 ist unverändert; bestehende
  Datenbanken sind nicht betroffen, denn angewendete Migrationen laufen nie erneut.
- Eine **neue Datenbank startet leer**: Kategorien und Stichwort-Regeln legt der Nutzer an oder
  übernimmt sie per Import („Hilfe ▸ Datenbank importieren"). Verwaiste Standardkategorien in
  alten Dateien sind normal und lassen sich deaktivieren oder löschen (siehe „Kategorien löschen").
  **Beachte:** Der Import übernimmt alle Kategorien der Quelldatei – eine zuvor gelöschte
  Kategorie kommt bei einem Import einer Datei, die sie enthält, wieder zurück.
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

**Automatischer Wechselkurs-Abruf:** Der Kurs liegt je Buchung als Schnappschuss in `rate_ppm`
(Migration 6), damit die Historie unabhängig von künftigen Abrufen stabil bleibt. Ein späterer
Abruf (z. B. Tageskurse der EZB) füllt nur den Vorschlag im Buchungs-Dialog – die Schnittstelle
dafür ist HBCores `ExchangeRateProviding`; das Schema ändert sich nicht.

Jede dieser Erweiterungen ist eine neue Migration; bestehende Daten bleiben unberührt.
