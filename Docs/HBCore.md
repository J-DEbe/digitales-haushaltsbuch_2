# HBCore – Modelle, Regeln, Schnittstellen

Reines Swift, nur Foundation. Kennt weder SQLite noch SwiftUI. Alles hier ist ohne Datenbank testbar.

## Was drin ist

| Datei | Inhalt |
|---|---|
| `Money.swift` | `Money.format(cents)` → „1.234,56 €“, auch `Money.format(cents, currency:)`; `Money.parse(text)` liest deutsche und englische Schreibweise |
| `CalendarDate.swift` | `CalendarDate` (Jahr/Monat/Tag, kein `Date`), `DateRange` (halboffen), `GermanMonths` |
| `Currency.swift` | `Currency` (ISO-4217-Code + Anzeige-Zeichen), `.eur`, `catalog` für die Auswahl im Dialog |
| `ExchangeRate.swift` | `ExchangeRate` (Kurs als ganze Zahl „ppm“: Euro je 1 Einheit × 1 000 000) mit `euroCents(from:)`, `parse`, `format`; `ExchangeRateProviding` (Schnittstelle für spätere automatische Kurse) |
| `Models.swift` | `Kind`, `BookingCategory`, `Booking` (inkl. `currency`, `rate`, `euroCents`), `BookingDraft`, `KeywordRule`, `Totals`, `YearlyReport` … |
| `ReportTabs.swift` | `ReportTab` + `ReportCategoryScope` (Tabs der Auswertung: alle / alle außer … / nur …), `YearlyReport.applying(_:)` (Zeilen filtern, Summen rechnen sich neu), `ReportTabsRepository` (Speicher-Schnittstelle) |
| `Errors.swift` | `LedgerError` (`.invalid` für Eingaben, `.database` für Datenbankfehler) |
| `Repositories.swift` | **Schnittstellen zur Datenhaltung** (Protokolle), die HBStore umsetzt |
| `LedgerService.swift` | Fachregeln für Kategorien, Buchungen, Summen, Jahresauswertung, Regeln |
| `BudgetService.swift` | Budgets, Übertrag je Monat, Status |
| `Categorization.swift` | `CategorizationStrategy` + `KeywordStrategy` |

## Schnittstellen nach außen

**Die Oberfläche benutzt nur diese beiden Services:**

```swift
LedgerService(repository:rules:budgets:strategy:rateProvider:)
  categories(includeInactive:)  usedKindsByCategory()  addCategory  ensureCategory  renameCategory  setCategoryActive
  deleteCategory(id:reassignTo:)
  bookings(year:month:kind:)  trashedBookings()  save(_ draft)  moveToTrash(id:)  restoreFromTrash(id:)
  years()  totals(year:month:)  yearlyReport(year:)
  knownPersons()  suggestedRate(for:date:)
  rules()  addRule  deleteRule  suggestCategory(description:)

BudgetService(budgets:ledger:defaultPolicy:)
  plan(year:) -> BudgetPlan      monthlyBudget(categoryID:year:)
  setBudget(categoryID:year:monthlyCents:)   copyBudgets(from:to:)
  addBudgets(categoryIDs:year:seedFromYear:policy:)   removeBudget(categoryID:year:)
  budgetYears()
  policy(categoryID:year:) -> BudgetPolicy   setPolicy(categoryID:year:policy:)
  overspentMonth(categoryID:year:month:) -> BudgetMonth?   overspendWarning(...) -> BudgetLine?
  applyOverspend(categoryID:year:month:action:)   // .spreadOverrun(scope:offsetUnused:) / .increaseYearly(cents:)
  static rollover(budget:spent:policy:)   static split(yearlyCents:)   static adjust(months:by:)
  static targetMonth(year:today:) -> Int?   static elapsed(year:today:) -> (month, dayFraction)?
```

**Die Datenhaltung muss diese Protokolle erfüllen** (`LedgerRepository`, `RuleRepository`, `BudgetRepository`).
Repositories enthalten *keine* Fachregeln, nur Speichern und Lesen.

## Wichtige Regeln

- `save` prüft: Betrag > 0, Kategorie existiert und ist aktiv (eine bestehende Buchung darf ihre inzwischen deaktivierte Kategorie behalten).
- **Kategorien sind art-neutral:** Die Art (Einnahme/Ausgabe) gehört zur Buchung, nicht zur Kategorie; eine Kategorie kann beides enthalten, Stichwort-Regeln schlagen art-neutral. `usedKindsByCategory()` leitet die Benutzung aus den Buchungen ab. Der Jahresbericht zeigt eine Netto-Zeile je Kategorie (`months` = Einnahmen − Ausgaben; `incomeMonths`/`expenseMonths` bleiben für die Einnahmen-/Ausgaben-Summen erhalten). Budget-`spent` ist Ausgaben minus Einnahmen derselben Kategorie – negativ möglich und nie überzogen; `unbudgeted` listet nur Kategorien mit Ausgaben.
- **Kategorien löschen:** `deleteCategory(id:reassignTo:)` hängt Buchungen und Budgets vorher auf die
  Zielkategorie um (Budgets gleicher Monate werden addiert, Stichwort-Regeln verschwinden mit). Ohne
  Ziel geht nur, was nicht gebraucht wird – die Datenbank schützt den Rest („Kategorie wird noch verwendet").
- **Fremdwährungen:** Buchungen können in jeder Währung erfasst werden (`currency`); der Betrag ist dann in dieser Währung.
  Jede Fremdwährung braucht einen plausiblen Kurs (`rate`, Euro je 1 Einheit als ganze Zahl „ppm“); EUR rechnet
  nicht um (`rate` ist dann der Einheitskurs). `Booking.euroCents` rechnet über den **gespeicherten** Kurs um –
  der Historienwert bleibt also auch dann gleich, wenn sich Kurse später ändern.
- Budgetübertrag: Übriges wandert in den nächsten Monat **desselben Jahres**; am 1. Januar beginnt jede Kategorie bei 0.
  Was übergeht, entscheidet die `BudgetPolicy` je Budget (Kategorie + Jahr): `carryUnused` (Übriges übertragen),
  `carryOverspend` (Überziehungen mindern die Folgemonate), `warnOnOverspend` (Fenster nach einer Überziehung).
  Standard (auch für Budgets ohne eigenen Eintrag): alles an. `policy`/`setPolicy` lesen/schreiben die Regeln.
- **Überzüge auffangen:** `overspendWarning(categoryID:year:month:)` meldet den überzogenen Monat nur, wenn das
  Budget warnen will; `overspentMonth` meldet ihn immer. `applyOverspend` wirkt nur auf Monatsbeträge NACH dem
  überzogenen Monat: `.spreadOverrun(scope:offsetUnused:)` verteilt den Überzug gleichmäßig auf die Monate von
  `SpreadScope` (`.allFollowMonths` oder eine explizite `months([Int])`-Menge – „alle", „die nächsten N" und
  „beliebige Auswahl" sind nur verschiedene Mengen derselben Idee; scheitert, wenn die gewählten Monate zu klein
  sind). **Schutz gegen Doppelbuchung:** Leitet das Budget Überziehungen bereits automatisch über
  (`carryOverspend` an), wird Verteilen abgelehnt – der Überzug wäre sonst zweimal abgebucht (einmal carried,
  einmal aus den gespeicherten Beträgen gekürzt). `.increaseYearly(cents:)` bleibt dann zulässig: Es gleicht den
  Carry aus (Betrag wächst, Carry mindert das Verfügbare) statt ihn zu doppeln. **Anrechnung:** Mit
  `offsetUnused: true` dürfen nicht übertragene Reste früherer Monate den Überzug zuerst finanzieren – zu
  kürzen ist nur noch `Überzug − Anrechnung`; gerechnet mit derselben reinen `rollover`-Projektion
  (`carryUnused: true`), die auch die Oberflächen-Hinweise nutzen. Mit `carryUnused` an ist die Anrechnung
  automatisch 0 (die Reste stecken längst im Überzug – nie eine doppelte Gutschrift); decken sie alles, wird
  ehrlich nichts gekürzt. Beide Aktionen nutzen `adjust(months:by:)` (nie unter 0, Cent-Reste verteilt). Der
  Dezember hat keine Folgemonate – beide Aktionen lehnen ihn mit einer klaren Meldung ab (kein stilles Nichts).
  Die Scope-Validierung (Monate 1–12, alle nach dem Überzug-Monat, nicht leer, keine Duplikate) passiert der
  Service; die Oberfläche darf nur Gültiges anbieten, muss aber nicht vertrauen.
- **Budgets je Jahr auswählen:** Eine Kategorie ist für ein Jahr budgetiert, genau wenn Budgetzeilen dafür existieren.
  `plan(year:)` liefert nur diese Kategorien in `lines`; Kategorien mit Ausgaben ohne Budget wandern nach
  `BudgetPlan.unbudgeted` (die Ansicht zeigt sie separat). `addBudgets(categoryIDs:year:seedFromYear:)` legt sie an
  (Beträge aus dem Seed-Jahr, sonst 0; Vorhandenes wird übersprungen), `removeBudget(categoryID:year:)` entfernt ein
  Jahr. `budgetYears()` listet für die Jahresauswahl Jahre mit Budgets, Jahre mit Buchungen und das aktuelle Jahr
  ± 1. Jedes Jahr von `minYear` bis `maxYear` (1900–9999, s. DB-CHECK) ist per `isValidYear` planbar – auch Jahre
  ohne Buchungen, damit historische Budgets nachtragbar sind; die Schreibwege lehnen Jahre außerhalb
  dieser Spanne mit deutscher Meldung ab.
- **Budget-Fortschritt (`BudgetProgress`):** abgeleiteter Vergleich „gebraucht | Soll" – `usedFraction` =
  Σ Ausgaben ÷ Jahresbudget (kann über 1 liegen), `targetFraction` = planmäßiger Anteil bis heute: die vollen
  Monatsbeträge aller abgeschlossenen Monate plus der Tagesanteil (`dayFraction`, Tag ÷ Tage im Monat) im
  laufenden Monat, geteilt durch das Jahresbudget. Das Soll folgt damit der monatlichen Verteilung **und** ist
  tagesgenau (am 18.12. ist 18/31 des Dezember fällig). `BudgetService.elapsed(year:today:)` liefert die
  allgemeine Regel (vergangenes Jahr → Monat 12/voll, laufendes Jahr → Monat + Tagesanteil, Zukunft → `nil`;
  `targetMonth` ist deren Monat); `BudgetProgress.line(_:targetMonth:dayFraction:)` rechnet eine Budget-Zeile,
  `nil` gibt es nur ohne Jahresbudget.
- Statistiken (`totals`, `yearlyReport`, Budget-„ausgegeben") zählen *wirksame* Beträge ohne Papierkorb – immer in Euro.

## Erweitern

- **Andere Kategorisierung:** neue Struktur, die `CategorizationStrategy` erfüllt, im `LedgerService`-Init übergeben.
- **Automatische Wechselkurse:** Struktur, die `ExchangeRateProviding` erfüllt (z. B. Tageskurse am Buchungs-Tag abrufen),
  im `LedgerService`-Init als `rateProvider` übergeben. `suggestedRate(for:date:)` hat diese Quelle zuerst im Blick,
  sonst den Kurs der letzten Buchung in dieser Währung. Gespeichert wird immer der Kurs der Buchung (Schnappschuss).
- **Neue Währung in der Auswahl:** `Currency`-`catalog` (und ggf. ein Zeichen in `symbols`) ergänzen – mehr nicht.
- **Neue Fachfunktion:** Methode im passenden Service, Test dazu. Braucht sie neue Daten: Methode im Repository-Protokoll ergänzen und in HBStore umsetzen.
- **Andere Datenhaltung:** Repository-Protokolle neu umsetzen. HBCore bleibt unverändert.
