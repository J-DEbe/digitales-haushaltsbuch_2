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
    │                Budget-Editor wie in den Budgets; der rote „überzogen“-Text im Seitenpanel
    │                öffnet das Überzug-Fenster (OverspendSheet, siehe unten)
    ├── Categories/  Kategorien + Stichwort-Regeln
    ├── Budgets/     Jahresansicht (nur ausgewählte Kategorien je Jahr,
    │                „Ohne Budget" zugeklappt) + Editor + Kategorie-Auswahl (BudgetCategoryPicker)
    │                + Jahreswahl: Liste (Budget-/Buchungs-Jahre) und „Anderes Jahr …" für jedes Jahr;
    │                rote (überzogene) Monatszellen der Kategorie-Zeilen sind antippbar und öffnen
    │                das Überzug-Fenster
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

## Überzug behandeln (`OverspendSheet`)

Ein Fenster für alles, was einen überzogenen Monat angeht. Es öffnet automatisch nach der
**auslösenden** Buchung – also nur wenn GENAU DIESE den Monat erst überzogen hat (`BookingEditor`
prüft vor dem Speichern, ob der Monat schon überzogen war) – und jederzeit manuell über das
Budget-UI: rote Monatszellen im Jahresraster, „überzogen"-Text im Buchungen-Seitenpanel. Manuelles
Öffnen ignoriert `warnOnOverspend` (die Regel steuert nur das automatische Popup).

Was das Fenster zeigt, entscheidet die `BudgetPolicy` des Budgets:

- **Auto-Modus** (`carryOverspend` an): Der Überzug wird automatisch in die Folgemonate übertragen.
  Das Fenster bietet den **Ausgleich „Jahresbudget erhöhen"** (finanziert den Carry in einem Schritt,
  statt die Folgemonate spürbar schrumpfen zu lassen – Erhöhung und Carry heben sich auf, keine
  Doppelbuchung) plus „Manuell anpassen". **Verteilen fehlt absichtlich**: Es würde den Überzug
  doppelt abbuchen; die Domäne lehnt es für solche Budgets ohnehin ab.
- **Ohne Auto-Übertrag**: Der Überzug lässt sich auf frei wählbare Folgemonate verteilen (Chips je
  Monat für beliebige Auswahl, Schnellwahl „alle Folgemonate" bzw. „die nächsten N Monate",
  Live-Vorschau mit derselben `BudgetService.adjust`-Rechnung wie die Aktion, Warnung + deaktivierter
  Knopf, wenn die Auswahl den Überzug nicht ganz aufnehmen kann), das Jahresbudget erhöhen oder die
  Monate manuell anpassen (eingebetteter `BudgetEditor`).
- **Anrechnung „Übriges aus Vormonaten"** (nur ohne Auto-Übertrag, nur wenn „Übriges übertragen"
  aus ist und es früher übrig gab): Kippt den Kürzungsbetrag auf `Überzug − nicht übertragene Reste`
  – live in Vorschau, Kapazitätswarnung und Knopfbeschriftung; decken die Reste alles, steht das
  als Erklärung da und der Knopf bleibt aus. Gerechnet mit derselben `rollover`-Projektion wie der
  Hinweis und die Domäne – die Zahlen können nie auseinanderlaufen.
- **Übrige-Hinweis** (beide Modi): Ist „Übriges übertragen" aus und gibt es Reste, zeigt das Fenster,
  was eingeschaltet säße („…schrumpfte der Überzug auf …" bzw. „…wäre vollständig aufgefangen"),
  mit Sprung in den manuellen Editor, wo die Regel liegt.
- **Dezember**: es gibt keine Folgemonate – weder verteilen noch erhöhen; das Fenster sagt das
  ehrlich, lässt nur manuelles Anpassen.

## Neuen Bereich hinzufügen (z. B. „Sparziele“)

1. Ordner `Features/Savings/` mit `SavingsView.swift` anlegen (Vorlage: `ReportsView`).
2. In `ContentView.swift` einen `case savings` in `AppSection` ergänzen: Titel, Symbol, `SavingsView()`.
3. Fachlogik gehört in einen Service in HBCore, nicht in die Ansicht.

## Bewusste Vereinfachung

Keine eigenen ViewModel-Klassen: Ansichten laden direkt über die Services. Das hält die Menge Code klein. Wird eine Ansicht zu groß, ist ihr `load()` + `@State` der Ausgangspunkt für ein ViewModel.
