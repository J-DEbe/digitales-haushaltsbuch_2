# App – SwiftUI-Oberfläche

Nur Darstellung und Verdrahtung. Kein SQL, keine Fachregeln.

## Aufbau

```
Sources/App/
├── HaushaltsbuchApp.swift   @main, öffnet die Datenbank, zeigt bei Fehlern eine Fehlerseite
├── AppModel.swift           Verdrahtung: DatabaseManager → LedgerService, BudgetService; `revision`
├── Shell/
│   ├── ContentView.swift    Seitenleiste + `AppSection` (die Liste aller Bereiche)
│   └── Components.swift     MetricCard, MoneyText, PromptSheet, .errorAlert(_)
└── Features/                ein Ordner je Bereich
    ├── Dashboard/   Übersicht (Monat/Jahr)
    ├── Bookings/    Buchungen + Editor (inkl. Fremdwährung mit Kurs) + Papierkorb;
    │                ein Filter-Menü für Art und Kategorie – angeboten werden nur
    │                Kategorien mit Buchungen im gewählten Monat (die Summen im
    │                Footer folgen dem Filter);
    │                rechts daneben das Budget-Seitenpanel (BudgetMonthPanel) mit dem
    │                Monats-Fortschritt des gewählten Monats (ein-/ausblendbar, gemerkt);
    │                Klick auf eine Zeile setzt den Kategorie-Filter der Tabelle (Toggle,
    │                Zeile wird hervorgehoben); Stift/Papierkorb je Zeile öffnen denselben
    │                Budget-Editor wie in den Budgets
    ├── Categories/  Kategorien + Stichwort-Regeln
    ├── Budgets/     Jahresansicht (nur ausgewählte Kategorien je Jahr,
    │                „Ohne Budget" zugeklappt) + Editor + Kategorie-Auswahl (BudgetCategoryPicker)
    │                + Jahreswahl: Liste (Budget-/Buchungs-Jahre) und „Anderes Jahr …" für jedes Jahr
    ├── Reports/     Jahresübersicht mit konfigurierbaren Tabs (alle / alle außer … / nur …);
    │                jeder Tab merkt sich Tabelle oder Diagramm (Liniendiagramm „Jahr“ mit
    │                Monatsverlauf bzw. „Alle Jahre“; Prognose = Ø der letzten drei
    │                **abgeschlossenen** Perioden mit Daten (laufender Monat/Jahr zählt
    │                nicht mit), Fachregel in HBCore/ReportForecast.swift)
    └── Help/        Hilfe: Datenort (+ „Datenort ändern“), Sicherungen, Datenbank-Import, App-Info
```

## Wie Daten fließen

- Jede Ansicht holt `AppModel` aus der Umgebung (`@Environment(AppModel.self)`), lädt in `load()` über die Services und hält das Ergebnis in `@State`.
- Nach jeder Änderung ruft die Ansicht `model.didChange()`. Das erhöht `revision`; alle Ansichten laden über `.task(id: model.revision)` neu.
- Fehler: `LedgerError` hat deutsche Meldungen; Ansichten zeigen sie mit `.errorAlert($message)`.

## Neuen Bereich hinzufügen (z. B. „Sparziele“)

1. Ordner `Features/Savings/` mit `SavingsView.swift` anlegen (Vorlage: `ReportsView`).
2. In `ContentView.swift` einen `case savings` in `AppSection` ergänzen: Titel, Symbol, `SavingsView()`.
3. Fachlogik gehört in einen Service in HBCore, nicht in die Ansicht.

## Bewusste Vereinfachung

Keine eigenen ViewModel-Klassen: Ansichten laden direkt über die Services. Das hält die Menge Code klein. Wird eine Ansicht zu groß, ist ihr `load()` + `@State` der Ausgangspunkt für ein ViewModel.
