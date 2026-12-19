import SwiftUI
import HBCore

/// Jahresübersicht mit konfigurierbaren Tabs: Jeder Tab legt seine eigene
/// Kategorie-Auswahl fest (alle / alle außer … / nur …) und merkt sich seine
/// Anzeigart (Tabelle oder Diagramm). Zeilen und Summen werden aus dem
/// Jahresbericht abgeleitet – ausgeschlossene Kategorien zählen nicht zu den Summen.
/// Summenzeilen erscheinen nur, wenn der Tab mehr als eine Zeile hat und die
/// betreffende Art (Einnahmen/Ausgaben) überhaupt Zeilen enthält.
struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = CalendarDate.today.year
    @State private var years: [Int] = [CalendarDate.today.year]
    @State private var report = YearlyReport(year: CalendarDate.today.year, rows: [])
    /// Jahresberichte aller Jahre (ältestes zuerst); Grundlage des Mehrjahres-Diagramms.
    @State private var yearlyReports: [YearlyReport] = []
    @State private var tabs: [ReportTab] = []
    @State private var selectedTabID: ReportTab.ID?
    @State private var categories: [BookingCategory] = []
    @State private var editor: TabEditorRequest?
    @State private var message: String?
    /// Merkt, welches Diagramm der Schalter in der Tab-Leiste öffnet, wenn
    /// zurück von der Tabelle gewechselt wird.
    @State private var lastChart: ReportTabDisplay = .monthlyChart

    /// Anfrage für den Tab-Editor; `tab == nil` bedeutet „neuer Tab“.
    private struct TabEditorRequest: Identifiable {
        let id = UUID()
        let tab: ReportTab?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Kalenderjahr", selection: $year) {
                    ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                }
                .frame(width: 210)
                .disabled(display == .yearlyChart)   // im Mehrjahres-Diagramm ohne Wirkung
                tabStrip
            }
            if isChart {
                HStack {
                    Spacer()
                    chartRangePicker
                }
            }
            if isChart {
                chartContent
            } else {
                tableContent
            }
        }
        .padding()
        .navigationTitle("Auswertungen")
        .task(id: model.revision) { load() }
        .onChange(of: year) { _, _ in load() }
        .sheet(item: $editor) { request in
            ReportTabEditor(tab: request.tab, categories: categories) { saved in
                saveTab(saved)
            }
        }
        .errorAlert($message)
    }

    // MARK: Anzeigart (Tabelle / Diagramm)

    private var selectedTab: ReportTab? { tabs.first(where: { $0.id == selectedTabID }) }
    private var display: ReportTabDisplay { selectedTab?.display ?? .table }
    private var isChart: Bool { display != .table }

    /// Schalter in der Tab-Leiste: Tabelle ↔ zuletzt benutztes Diagramm.
    private func toggleDisplay() {
        guard let tab = selectedTab else { return }
        if tab.display == .table {
            setDisplay(lastChart)
        } else {
            lastChart = tab.display
            setDisplay(.table)
        }
    }

    private func setDisplay(_ newDisplay: ReportTabDisplay) {
        guard let tab = selectedTab else { return }
        var updated = tab
        updated.display = newDisplay
        saveTab(updated)
    }

    /// Auswahl „Jahr | Alle Jahre“; nur im Diagramm-Modus sichtbar.
    private var chartRangePicker: some View {
        Picker("Zeitraum", selection: Binding(
            get: { display == .yearlyChart ? ReportTabDisplay.yearlyChart : ReportTabDisplay.monthlyChart },
            set: { setDisplay($0) }
        )) {
            Text("Jahr").tag(ReportTabDisplay.monthlyChart)
            Text("Alle Jahre").tag(ReportTabDisplay.yearlyChart)
        }
        .pickerStyle(.segmented)
        .frame(width: 220)
        .labelsHidden()
    }

    // MARK: Inhalt

    @ViewBuilder
    private var tableContent: some View {
        let scoped = currentReport
        ScrollView([.horizontal, .vertical]) {
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Kategorie").gridColumnAlignment(.leading)
                    ForEach(0..<12, id: \.self) { Text(GermanMonths.short[$0]) }
                    Text("Jahr")
                }
                .font(.headline)
                Divider()
                ForEach(scoped.rows) { row in
                    GridRow {
                        Text(row.name)
                        ForEach(0..<12, id: \.self) { MoneyText(cents: row.months[$0], dashForZero: true) }
                        MoneyText(cents: row.total).fontWeight(.semibold)
                    }
                }
                // Die Summenblöcke lohnen sich nur über mehr als einer Zeile: Eine
                // einzelne Zeile zeigt Monats- und Jahressumme bereits selbst.
                if scoped.rows.count > 1 {
                    Divider()
                    if scoped.hasIncomeRows { summaryRow("Einnahmen gesamt", scoped.incomeByMonth) }
                    if scoped.hasExpenseRows { summaryRow("Ausgaben gesamt", scoped.expenseByMonth) }
                    summaryRow("Saldo", scoped.balanceByMonth)
                }
            }
            .padding(.bottom, 8)
        }
        if scoped.rows.isEmpty {
            Text(report.rows.isEmpty
                 ? "Keine Buchungen in diesem Jahr."
                 : "Keine Buchungen in dieser Auswahl im Jahr \(year).")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var chartContent: some View {
        if display == .monthlyChart {
            let data = monthlyChartData
            chartView(data,
                      xLabel: { GermanMonths.short[$0 - 1] },
                      emptyText: report.rows.isEmpty
                               ? "Keine Buchungen in diesem Jahr."
                               : "Keine Buchungen in dieser Auswahl im Jahr \(year).")
        } else {
            let data = yearlyChartData
            chartView(data,
                      xLabel: { String($0) },
                      emptyText: "Keine Buchungen in dieser Auswahl.")
        }
    }

    @ViewBuilder
    private func chartView(_ data: (points: [FlowPoint], forecast: [FlowPoint]),
                           xLabel: @escaping (Int) -> String,
                           emptyText: String) -> some View {
        if data.points.allSatisfy({ $0.income == nil && $0.expense == nil }) {
            Text(emptyText).foregroundStyle(.secondary)
        } else {
            FlowChart(points: data.points, forecast: data.forecast, xLabel: xLabel)
        }
    }

    private func summaryRow(_ title: String, _ values: [Int]) -> some View {
        GridRow {
            Text(title).fontWeight(.semibold)
            ForEach(0..<12, id: \.self) { MoneyText(cents: values[$0], dashForZero: true) }
            MoneyText(cents: values.reduce(0, +))
        }
        .fontWeight(.semibold)
    }

    /// Jahresbericht, eingeschränkt auf die Kategorie-Auswahl des gewählten Tabs.
    private var currentReport: YearlyReport {
        guard let tab = selectedTab else { return report }
        return report.applying(tab.scope)
    }

    // MARK: Diagramm-Daten

    /// Monatsverlauf des gewählten Jahres; Prognose nur im laufenden Jahr, bis Dezember.
    private var monthlyChartData: (points: [FlowPoint], forecast: [FlowPoint]) {
        let scoped = currentReport
        let today = CalendarDate.today
        let throughMonth = (year == today.year) ? today.month : 12
        let hasIncome = scoped.hasIncomeRows
        let hasExpense = scoped.hasExpenseRows
        let points = (0..<12).map { month in
            FlowPoint(x: month + 1,
                      income: hasIncome ? scoped.incomeByMonth[month] : nil,
                      expense: hasExpense ? scoped.expenseByMonth[month] : nil)
        }
        var forecast: [FlowPoint] = []
        if year == today.year, throughMonth < 12 {
            let incomeTail = ReportForecast.remainingMonths(of: scoped, kind: .income, throughMonth: throughMonth)
            let expenseTail = ReportForecast.remainingMonths(of: scoped, kind: .expense, throughMonth: throughMonth)
            forecast = ((throughMonth + 1)...12).map { month in
                let index = month - throughMonth - 1
                return FlowPoint(x: month,
                                 income: incomeTail.indices.contains(index) ? incomeTail[index] : nil,
                                 expense: expenseTail.indices.contains(index) ? expenseTail[index] : nil)
            }
        }
        return (points, forecast)
    }

    /// Ein Stützpunkt je Jahr; Prognose für das Jahr nach dem letzten – nur für
    /// Arten, die im Tab überhaupt vorkommen („kommt nur eine Art vor, wird
    /// auch nur diese gezeigt“).
    private var yearlyChartData: (points: [FlowPoint], forecast: [FlowPoint]) {
        let scope = selectedTab?.scope ?? .all
        let scoped = yearlyReports.map { $0.applying(scope) }
        let hasIncome = scoped.contains { $0.hasIncomeRows }
        let hasExpense = scoped.contains { $0.hasExpenseRows }
        let points = scoped.map { report in
            FlowPoint(x: report.year,
                      income: hasIncome ? report.totals.income : nil,
                      expense: hasExpense ? report.totals.expense : nil)
        }
        var forecast: [FlowPoint] = []
        // Das laufende Jahr darf als Stützpunkt gezeichnet werden, geht aber nicht
        // in die Durchschnitts-Grundlage der Prognose.
        let incomeForecast = hasIncome ? ReportForecast.nextYear(of: scoped, kind: .income, currentYear: CalendarDate.today.year) : nil
        let expenseForecast = hasExpense ? ReportForecast.nextYear(of: scoped, kind: .expense, currentYear: CalendarDate.today.year) : nil
        if incomeForecast != nil || expenseForecast != nil {
            let nextYear = (scoped.map(\.year).max() ?? year) + 1
            forecast = [FlowPoint(x: nextYear, income: incomeForecast, expense: expenseForecast)]
        }
        return (points, forecast)
    }

    // MARK: Tab-Leiste

    private var tabStrip: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs) { tab in
                        TabChip(title: tab.name, selected: tab.id == selectedTabID) {
                            selectedTabID = tab.id
                        }
                        .contextMenu {
                            Button("Bearbeiten …") { editor = TabEditorRequest(tab: tab) }
                            Button("Löschen", role: .destructive) { deleteTab(tab) }
                                .disabled(tabs.count <= 1)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            Button {
                editor = TabEditorRequest(tab: nil)
            } label: {
                Image(systemName: "plus")
            }
            .help("Neuen Tab anlegen")
            Button {
                toggleDisplay()
            } label: {
                Image(systemName: isChart ? "tablecells" : "chart.xyaxis.line")
            }
            .help(isChart ? "Als Tabelle anzeigen" : "Als Diagramm anzeigen")
        }
    }

    // MARK: Laden & Speichern

    private func load() {
        do {
            years = try model.ledger.years()
            if !years.contains(year) { years.append(year); years.sort(by: >) }
            report = try model.ledger.yearlyReport(year: year)
            yearlyReports = try model.ledger.yearlyReports()
            categories = try model.ledger.categories(includeInactive: true)
            var loaded = try model.reportTabs.loadTabs()
            if loaded.isEmpty {
                // Erstbenutzung: ein Standard-Tab, der alles zeigt (wie bisher).
                loaded = [ReportTab.makeDefault()]
                try model.reportTabs.saveTabs(loaded)
            }
            tabs = loaded
            if selectedTabID == nil || !tabs.contains(where: { $0.id == selectedTabID }) {
                selectedTabID = tabs.first?.id
            }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Legt einen Tab an oder ändert ihn und wählt ihn aus.
    private func saveTab(_ tab: ReportTab) {
        do {
            var updated = tabs
            if let index = updated.firstIndex(where: { $0.id == tab.id }) {
                updated[index] = tab
            } else {
                updated.append(tab)
            }
            try model.reportTabs.saveTabs(updated)
            tabs = updated
            selectedTabID = tab.id
        } catch {
            message = error.localizedDescription
        }
    }

    /// Entfernt einen Tab; der letzte Tab bleibt immer bestehen.
    private func deleteTab(_ tab: ReportTab) {
        do {
            let updated = tabs.filter { $0.id != tab.id }
            guard !updated.isEmpty else { return }
            try model.reportTabs.saveTabs(updated)
            tabs = updated
            if selectedTabID == tab.id { selectedTabID = updated.first?.id }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Wählbarer Tab-Button (Pill-Form); rechtsklick öffnet das Bearbeiten-/Löschen-Menü.
private struct TabChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.2)) : AnyShapeStyle(.quaternary), in: Capsule())
        .foregroundStyle(selected ? Color.accentColor : Color.primary)
        .contentShape(Capsule())
    }
}