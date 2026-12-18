import SwiftUI
import HBCore

/// Jahresübersicht mit konfigurierbaren Tabs: Jeder Tab legt seine eigene
/// Kategorie-Auswahl fest (alle / alle außer … / nur …). Zeilen und Summen werden aus
/// dem Jahresbericht abgeleitet – ausgeschlossene Kategorien zählen nicht zu den Summen.
/// Summenzeilen erscheinen nur, wenn der Tab mehr als eine Zeile hat und die betreffende
/// Art (Einnahmen/Ausgaben) überhaupt Zeilen enthält.
struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = CalendarDate.today.year
    @State private var years: [Int] = [CalendarDate.today.year]
    @State private var report = YearlyReport(year: CalendarDate.today.year, rows: [])
    @State private var tabs: [ReportTab] = []
    @State private var selectedTabID: ReportTab.ID?
    @State private var categories: [BookingCategory] = []
    @State private var editor: TabEditorRequest?
    @State private var message: String?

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
                tabStrip
            }
            let scoped = currentReport
            Text(headerLine(scoped))
                .font(.headline)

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

    /// Jahresbericht, eingeschränkt auf die Kategorie-Auswahl des gewählten Tabs.
    private var currentReport: YearlyReport {
        guard let tab = tabs.first(where: { $0.id == selectedTabID }) else { return report }
        return report.applying(tab.scope)
    }

    /// Kopfzeile: Jahr, dann nur die Abschnitte, die der Tab tatsächlich enthält.
    private func headerLine(_ report: YearlyReport) -> String {
        var parts = [String(report.year)]
        if report.hasIncomeRows { parts.append("Einnahmen \(Money.format(report.totals.income))") }
        if report.hasExpenseRows { parts.append("Ausgaben \(Money.format(report.totals.expense))") }
        parts.append("Saldo \(Money.format(report.totals.balance))")
        return parts.joined(separator: " · ")
    }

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

    private func load() {
        do {
            years = try model.ledger.years()
            if !years.contains(year) { years.append(year); years.sort(by: >) }
            report = try model.ledger.yearlyReport(year: year)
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