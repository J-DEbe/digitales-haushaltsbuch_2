import SwiftUI
import HBCore

private enum BudgetMode: String, CaseIterable, Identifiable {
    case month = "Monat"
    case year = "Jahr"
    var id: String { rawValue }
}

private func color(for status: BudgetStatus) -> Color {
    switch status {
    case .ok: return .green
    case .warning: return .orange
    case .over: return .red
    }
}

/// Budgets je Kategorie – angezeigt werden nur die Kategorien, die für das gewählte Jahr
/// ausdrücklich ein Budget haben (per „Kategorie hinzufügen“ oder „Übernehmen“ angelegt,
/// per Papierkorb wieder entfernt). Übriges Budget wird in den nächsten Monat desselben
/// Jahres übertragen. Kategorien mit Ausgaben ohne Budget stehen separat unter „Ohne Budget“.
/// - Monat: Fortschritt je Kategorie für einen Monat.
/// - Jahr:  verbleibendes Budget am Ende jedes Monats (inkl. Übertrag) für alle Monate auf einen Blick.
struct BudgetsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = CalendarDate.today.year
    @State private var month = CalendarDate.today.month
    @State private var mode: BudgetMode = .month
    /// Jahre mit Budgets plus aktuelles Jahr und seine Nachbarn (neueste zuerst).
    @State private var years: [Int] = [CalendarDate.today.year]
    @State private var plan = BudgetPlan(year: CalendarDate.today.year, lines: [])
    /// Ausgaben-Kategorien ohne Budget im gewählten Jahr (für den Auswahl-Dialog).
    @State private var candidates: [BookingCategory] = []
    @State private var editing: BookingCategory?
    @State private var removing: BookingCategory?
    @State private var adding = false
    @State private var confirmCopy = false
    @State private var showYearPrompt = false
    @State private var message: String?
    /// Ob die Sektion „Ohne Budget“ ausgeklappt ist (geklappt standardmäßig;
    /// gemeinsamer Zustand für Monats- und Jahresansicht).
    @State private var showUnbudgeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Ansicht", selection: $mode) {
                    ForEach(BudgetMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                Picker("Jahr", selection: $year) {
                    ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                }
                .frame(width: 130)
                Button { showYearPrompt = true } label: { Image(systemName: "calendar") }
                    .help("Anderes Jahr wählen … (auch Jahre ohne Buchungen oder Budgets)")
                if mode == .month {
                    Picker("Monat", selection: $month) {
                        ForEach(1...12, id: \.self) { Text(GermanMonths.names[$0 - 1]).tag($0) }
                    }
                    .frame(width: 190)
                }
                Spacer()
                Button("Kategorie hinzufügen") { adding = true }
                Button("Budgets von \(String(year - 1)) übernehmen") { confirmCopy = true }
            }

            if plan.lines.isEmpty && plan.unbudgeted.isEmpty {
                emptyView
            } else if mode == .month {
                monthView
            } else {
                yearView
            }
        }
        .padding()
        .navigationTitle("Budgets")
        .task(id: model.revision) { load() }
        .onChange(of: year) { _, _ in load() }
        .sheet(item: $editing) { category in
            BudgetEditor(category: category, year: year)
        }
        .sheet(isPresented: $adding) {
            BudgetCategoryPicker(year: year, candidates: candidates,
                                 preselected: Set(plan.unbudgeted.map { $0.category.id }))
        }
        .sheet(isPresented: $showYearPrompt) {
            PromptSheet(title: "Anderes Jahr wählen",
                        label: "Jahr der Budgets (\(BudgetService.minYear)–\(BudgetService.maxYear)). Auch Jahre ohne Buchungen oder Budgets sind möglich – zum Nachtragen historischer Budgets.",
                        initial: String(year),
                        submitTitle: "Übernehmen") { text in
                let clean = text.trimmingCharacters(in: .whitespaces)
                guard let value = Int(clean), BudgetService.isValidYear(value) else {
                    throw LedgerError.invalid("Bitte ein Jahr zwischen \(BudgetService.minYear) und \(BudgetService.maxYear) eingeben.")
                }
                year = value
            }
        }
        .confirmationDialog("Budget „\(removing?.name ?? "")“ für \(year) entfernen?",
                            isPresented: Binding(get: { removing != nil },
                                                 set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) { removeBudget() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Monatsbeträge entfallen in \(year). Budgets in anderen Jahren bleiben erhalten.")
        }
        .confirmationDialog("Budgets von \(String(year - 1)) nach \(String(year)) kopieren?", isPresented: $confirmCopy) {
            Button("Kopieren") { copyFromPreviousYear() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Vorhandene Budgets dieser Kategorien in \(String(year)) werden ersetzt.")
        }
        .errorAlert($message)
    }

    // MARK: Leerer Zustand

    private var emptyView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Für \(year) gibt es noch keine Budgets.")
                .foregroundStyle(.secondary)
            Text("„Kategorie hinzufügen“ legt einzelne Kategorien an, „Budgets von \(String(year - 1)) übernehmen“ kopiert alle Kategorien des Vorjahres.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    // MARK: Monatsansicht

    private var monthView: some View {
        let total = plan.total(month: month)
        return VStack(alignment: .leading, spacing: 10) {
            List {
                ForEach(plan.lines) { line in
                    monthRow(name: line.category.name, data: line.months[month - 1], line: line)
                }
                Section {
                    monthRow(name: "Gesamt", data: total, line: nil).fontWeight(.semibold)
                }
                if !plan.unbudgeted.isEmpty {
                    Section {
                        DisclosureGroup("Ohne Budget (\(plan.unbudgeted.count))", isExpanded: $showUnbudgeted) {
                            ForEach(plan.unbudgeted) { line in
                                monthRow(name: line.category.name, data: line.months[month - 1], line: nil)
                            }
                        }
                    }
                }
            }
            Text("Verfügbar = Budget des Monats + Übertrag aus den Vormonaten. Welche Beträge übergehen, legt die Übertrags-Regel des Budgets fest (Stift-Symbol im Budget). Am 1. Januar beginnt jede Kategorie wieder bei 0.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Eine Zeile der Monatsansicht. `line == nil` (Gesamt, Kategorien ohne Budget): nur Anzeige.
    private func monthRow(name: String, data: BudgetMonth, line: BudgetLine?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                Text("ausgegeben \(Money.format(data.spent)) von \(Money.format(data.available))").monospacedDigit()
                Text(data.remaining >= 0 ? "übrig \(Money.format(data.remaining))" : "überzogen \(Money.format(-data.remaining))")
                    .monospacedDigit()
                    .foregroundStyle(color(for: data.status))
                    .frame(width: 170, alignment: .trailing)
                if let line {
                    Button { editing = line.category } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless).help("Budget bearbeiten")
                    Button { removing = line.category } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Budget in \(year) entfernen")
                }
            }
            ProgressView(value: min(data.fractionUsed, 1))
                .tint(color(for: data.status))
            if data.carryIn != 0 {
                Text("davon Übertrag \(Money.format(data.carryIn)) · Monatsbudget \(Money.format(data.budget))")
                    .font(.caption).foregroundStyle(.secondary)
            } else if data.budget > 0 {
                Text("Monatsbudget \(Money.format(data.budget))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: Jahresansicht

    private var yearView: some View {
        // Wie weit ist das gewählte Jahr heute vergangen (tagesgenau)? Zukunft: nichts vergangen.
        let elapsed = BudgetService.elapsed(year: year, today: .today)
        // Soll-Kurve der Gesamtzeile: die Monatsbudgets aller Budgetzeilen summiert.
        let totalBudgets = (1...12).map { plan.total(month: $0).budget }
        return VStack(alignment: .leading, spacing: 10) {
            ScrollView([.horizontal, .vertical]) {
                Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text("Kategorie").gridColumnAlignment(.leading)
                        ForEach(0..<12, id: \.self) { Text(GermanMonths.short[$0]) }
                        Text("Budget Jahr")
                        Text("Ausgaben Jahr")
                        Text("")
                    }
                    .font(.headline)
                    Divider()
                    ForEach(plan.lines) { line in
                        GridRow {
                            Text(line.category.name)
                            ForEach(0..<12, id: \.self) { remainingCell(line.months[$0]) }
                            MoneyText(cents: line.yearBudget, dashForZero: true)
                            MoneyText(cents: line.yearSpent, dashForZero: true)
                            HStack(spacing: 6) {
                                Button { editing = line.category } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.borderless)
                                Button { removing = line.category } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).help("Budget in \(year) entfernen")
                            }
                        }
                        GridRow {
                            progressCell(spentCents: line.yearSpent, monthlyBudgets: line.months.map(\.budget),
                                         elapsed: elapsed)
                                .gridCellColumns(16)
                        }
                    }
                    Divider()
                    GridRow {
                        Text("Gesamt").fontWeight(.semibold)
                        ForEach(1...12, id: \.self) { remainingCell(plan.total(month: $0)) }
                        MoneyText(cents: plan.yearBudget, dashForZero: true)
                        MoneyText(cents: plan.yearSpent, dashForZero: true)
                        Text("")
                    }
                    .fontWeight(.semibold)
                    GridRow {
                        progressCell(spentCents: plan.yearSpent, monthlyBudgets: totalBudgets,
                                     elapsed: elapsed)
                            .gridCellColumns(16)
                    }
                    if !plan.unbudgeted.isEmpty {
                        Divider()
                        GridRow {
                            Button(action: { showUnbudgeted.toggle() }) {
                                HStack(spacing: 4) {
                                    Image(systemName: showUnbudgeted ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                    Text("Ohne Budget (\(plan.unbudgeted.count))")
                                }
                            }
                            .buttonStyle(.plain)
                            .fontWeight(.semibold)
                        }
                        if showUnbudgeted {
                            ForEach(plan.unbudgeted) { line in
                                GridRow {
                                    Text(line.category.name)
                                    ForEach(0..<12, id: \.self) { spentCell(line.months[$0]) }
                                    Text("–")
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                    MoneyText(cents: line.yearSpent, dashForZero: true)
                                        .foregroundStyle(.red)
                                    Text("")
                                }
                            }
                        }
                    }
                }
            }
            Text("Die Monatswerte zeigen das verbleibende Budget am Monatsende (inkl. Übertrag). Rot = überzogen. Unter „Ohne Budget“: Ausgaben ohne Budget, rot = gebuchter Betrag.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    /// Fortschrittszeile unter einer Budget-Zeile (oder unter „Gesamt“): Balken mit Soll-Marke.
    /// Kein Balken ohne Jahresbudget; zukünftige Jahre zeigen einen leeren grauen Balken.
    /// `elapsed` (s. `BudgetService.elapsed`) steuert Monat und Tagesanteil des Soll.
    private func progressCell(spentCents: Int, monthlyBudgets: [Int],
                              elapsed: (month: Int, dayFraction: Double)?) -> some View {
        Group {
            if let elapsed, let progress = BudgetProgress(spentCents: spentCents,
                                                          monthlyBudgets: monthlyBudgets,
                                                          targetMonth: elapsed.month,
                                                          dayFraction: elapsed.dayFraction) {
                ProgressBarWithTarget(usedFraction: progress.usedFraction,
                                      targetFraction: progress.targetFraction)
            } else if elapsed == nil && monthlyBudgets.reduce(0, +) > 0 {
                ProgressBarWithTarget(usedFraction: 0, targetFraction: 0, idle: true)
            } else {
                EmptyView()
            }
        }
    }

    private func remainingCell(_ data: BudgetMonth) -> some View {
        let isEmpty = data.budget == 0 && data.carryIn == 0 && data.spent == 0
        return Text(isEmpty ? "–" : Money.format(data.remaining, symbol: false))
            .monospacedDigit()
            .foregroundStyle(isEmpty ? Color.secondary : (data.remaining < 0 ? Color.red : Color.primary))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Zelle der „Ohne Budget“-Sektion: der gebuchte Betrag des Monats (rot, wenn gebucht).
    private func spentCell(_ data: BudgetMonth) -> some View {
        Text(data.spent == 0 ? "–" : Money.format(data.spent, symbol: false))
            .monospacedDigit()
            .foregroundStyle(data.spent == 0 ? Color.secondary : Color.red)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: Laden und Aktionen

    private func load() {
        do {
            plan = try model.budgets.plan(year: year)
            // Das aktuell gewählte Jahr steht immer in der Liste (auch bei freier Eingabe).
            years = Array(Set(try model.budgets.budgetYears()).union([year])).sorted(by: >)
            let budgeted = Set(plan.lines.map { $0.category.id })
            candidates = try model.ledger.categories(kind: .expense, includeInactive: true)
                .filter { !budgeted.contains($0.id) }
        } catch {
            message = error.localizedDescription
        }
    }

    private func removeBudget() {
        guard let category = removing else { return }
        do {
            try model.budgets.removeBudget(categoryID: category.id, year: year)
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
        removing = nil
    }

    private func copyFromPreviousYear() {
        do {
            try model.budgets.copyBudgets(from: year - 1, to: year)
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
    }
}