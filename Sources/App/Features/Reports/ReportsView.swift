import SwiftUI
import HBCore

/// Jahresübersicht: je Kategorie zwölf Monatssummen und die Jahressumme, darunter Einnahmen, Ausgaben und Saldo.
struct ReportsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = CalendarDate.today.year
    @State private var years: [Int] = [CalendarDate.today.year]
    @State private var report = YearlyReport(year: CalendarDate.today.year, rows: [])
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Kalenderjahr", selection: $year) {
                    ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                }
                .frame(width: 210)
                Spacer()
            }
            let totals = report.totals
            Text("\(String(report.year)) · Einnahmen \(Money.format(totals.income)) · Ausgaben \(Money.format(totals.expense)) · Saldo \(Money.format(totals.balance))")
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
                    ForEach(report.rows) { row in
                        GridRow {
                            Text(row.name)
                            ForEach(0..<12, id: \.self) { MoneyText(cents: row.months[$0], dashForZero: true) }
                            MoneyText(cents: row.total).fontWeight(.semibold)
                        }
                    }
                    Divider()
                    summaryRow("Einnahmen gesamt", report.incomeByMonth)
                    summaryRow("Ausgaben gesamt", report.expenseByMonth)
                    summaryRow("Saldo", report.balanceByMonth)
                }
                .padding(.bottom, 8)
            }
        }
        .padding()
        .navigationTitle("Auswertungen")
        .task(id: model.revision) { load() }
        .onChange(of: year) { _, _ in load() }
        .errorAlert($message)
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
        } catch {
            message = error.localizedDescription
        }
    }
}
