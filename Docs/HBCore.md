# HBCore – Modelle, Regeln, Schnittstellen

Reines Swift, nur Foundation. Kennt weder SQLite noch SwiftUI. Alles hier ist ohne Datenbank testbar.

## Was drin ist

| Datei | Inhalt |
|---|---|
| `Money.swift` | `Money.format(cents)` → „1.234,56 €“; `Money.parse(text)` liest deutsche und englische Schreibweise |
| `CalendarDate.swift` | `CalendarDate` (Jahr/Monat/Tag, kein `Date`), `DateRange` (halboffen), `GermanMonths` |
| `Models.swift` | `Kind`, `BookingCategory`, `Booking`, `BookingDraft`, `KeywordRule`, `Totals`, `YearlyReport` … |
| `Errors.swift` | `LedgerError` (`.invalid` für Eingaben, `.database` für Datenbankfehler) |
| `Repositories.swift` | **Schnittstellen zur Datenhaltung** (Protokolle), die HBStore umsetzt |
| `LedgerService.swift` | Fachregeln für Kategorien, Buchungen, Summen, Jahresauswertung, Regeln |
| `BudgetService.swift` | Budgets, Übertrag je Monat, Status |
| `Categorization.swift` | `CategorizationStrategy` + `KeywordStrategy` |

## Schnittstellen nach außen

**Die Oberfläche benutzt nur diese beiden Services:**

```swift
LedgerService(repository:rules:strategy:)
  categories(kind:includeInactive:)  addCategory  ensureCategory  renameCategory  setCategoryActive
  bookings(year:month:kind:)  trashedBookings()  save(_ draft)  moveToTrash(id:)  restoreFromTrash(id:)
  years()  totals(year:month:)  yearlyReport(year:)
  rules(kind:)  addRule  deleteRule  suggestCategory(description:kind:)

BudgetService(budgets:ledger:carryOverspend:)
  plan(year:) -> BudgetPlan      monthlyBudget(categoryID:year:)
  setBudget(categoryID:year:monthlyCents:)   copyBudgets(from:to:)
  static rollover(budget:spent:carryOverspend:)   static split(yearlyCents:)
```

**Die Datenhaltung muss diese Protokolle erfüllen** (`LedgerRepository`, `RuleRepository`, `BudgetRepository`).
Repositories enthalten *keine* Fachregeln, nur Speichern und Lesen.

## Wichtige Regeln

- `save` prüft: Betrag > 0, Kategorie passt zur Art, Kategorie aktiv (eine bestehende Buchung darf ihre inzwischen deaktivierte Kategorie behalten).
- Budgetübertrag: Übriges wandert in den nächsten Monat **desselben Jahres**; am 1. Januar beginnt jede Kategorie bei 0.
  `carryOverspend` (Standard `true`): Überziehungen mindern die Folgemonate; bei `false` wird nur Übriges übertragen.
- Statistiken (`totals`, `yearlyReport`, Budget-„ausgegeben“) zählen *wirksame* Beträge ohne Papierkorb.

## Erweitern

- **Andere Kategorisierung:** neue Struktur, die `CategorizationStrategy` erfüllt, im `LedgerService`-Init übergeben.
- **Neue Fachfunktion:** Methode im passenden Service, Test dazu. Braucht sie neue Daten: Methode im Repository-Protokoll ergänzen und in HBStore umsetzen.
- **Andere Datenhaltung:** Repository-Protokolle neu umsetzen. HBCore bleibt unverändert.
