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

/// Budgets je Kategorie. Übriges Budget wird in den nächsten Monat desselben Jahres übertragen.
/// - Monat: Fortschritt je Kategorie für einen Monat.
/// - Jahr:  verbleibendes Budget am Ende jedes Monats (inkl. Übertrag) für alle Monate auf einen Blick.
struct BudgetsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = CalendarDate.today.year
    @State private var month = CalendarDate.today.month
    @State private var mode: BudgetMode = .month
    @State private var plan = BudgetPlan(year: CalendarDate.today.year, lines: [])
    @State private var editing: BookingCategory?
    @State private var confirmCopy = false
    @State private var message: String?

    private var yearOptions: [Int] {
        let current = CalendarDate.today.year
        return Array(Set([current - 1, current, current + 1, year])).sorted(by: >)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Ansicht", selection: $mode) {
                    ForEach(BudgetMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                Picker("Jahr", selection: $year) {
                    ForEach(yearOptions, id: \.self) { Text(String($0)).tag($0) }
                }
                .frame(width: 130)
                if mode == .month {
                    Picker("Monat", selection: $month) {
                        ForEach(1...12, id: \.self) { Text(GermanMonths.names[$0 - 1]).tag($0) }
                    }
                    .frame(width: 190)
                }
                Spacer()
                Button("Budgets von \(String(year - 1)) übernehmen") { confirmCopy = true }
            }

            if mode == .month { monthView } else { yearView }
        }
        .padding()
        .navigationTitle("Budgets")
        .task(id: model.revision) { load() }
        .onChange(of: year) { _, _ in load() }
        .sheet(item: $editing) { category in
            BudgetEditor(category: category, year: year)
        }
        .confirmationDialog("Budgets von \(String(year - 1)) nach \(String(year)) kopieren?", isPresented: $confirmCopy) {
            Button("Kopieren") { copyFromPreviousYear() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Vorhandene Budgets dieser Kategorien in \(String(year)) werden ersetzt.")
        }
        .errorAlert($message)
    }

    // MARK: Monatsansicht

    private var monthView: some View {
        let total = plan.total(month: month)
        return VStack(alignment: .leading, spacing: 10) {
            List {
                ForEach(plan.lines) { line in
                    monthRow(name: line.category.name, data: line.months[month - 1], category: line.category)
                }
                Section {
                    monthRow(name: "Gesamt", data: total, category: nil).fontWeight(.semibold)
                }
            }
            Text("Verfügbar = Budget des Monats + Übertrag aus den Vormonaten. Am 1. Januar beginnt jede Kategorie wieder bei 0.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func monthRow(name: String, data: BudgetMonth, category: BookingCategory?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                Text("ausgegeben \(Money.format(data.spent)) von \(Money.format(data.available))").monospacedDigit()
                Text(data.remaining >= 0 ? "übrig \(Money.format(data.remaining))" : "überzogen \(Money.format(-data.remaining))")
                    .monospacedDigit()
                    .foregroundStyle(color(for: data.status))
                    .frame(width: 170, alignment: .trailing)
                if let category {
                    Button { editing = category } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless).help("Budget bearbeiten")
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
        VStack(alignment: .leading, spacing: 10) {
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
                            Button { editing = line.category } label: { Image(systemName: "pencil") }
                                .buttonStyle(.borderless)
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
                }
            }
            Text("Die Monatswerte zeigen das verbleibende Budget am Monatsende (inkl. Übertrag). Rot = überzogen.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func remainingCell(_ data: BudgetMonth) -> some View {
        let isEmpty = data.budget == 0 && data.carryIn == 0 && data.spent == 0
        return Text(isEmpty ? "–" : Money.format(data.remaining, symbol: false))
            .monospacedDigit()
            .foregroundStyle(isEmpty ? Color.secondary : (data.remaining < 0 ? Color.red : Color.primary))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    // MARK: Laden und Aktionen

    private func load() {
        do {
            plan = try model.budgets.plan(year: year)
        } catch {
            message = error.localizedDescription
        }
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
