import SwiftUI
import AppKit
import HBCore

/// Einnahmen, Ausgaben und Saldo für den aktuellen Monat und das aktuelle Jahr.
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    @State private var month = Totals()
    @State private var year = Totals()
    @State private var message: String?

    private var today: CalendarDate { CalendarDate.today }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                section(caption: "Aktueller Kalendermonat", title: "\(GermanMonths.names[today.month - 1]) \(today.year)", totals: month)
                section(caption: "Gesamtes Kalenderjahr", title: String(today.year), totals: year)
                Button("Backup jetzt erstellen", action: backup)
                Text("Daten: \(model.manager.databaseURL.path)")
                    .font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Übersicht")
        .task(id: model.revision) { load() }
        .errorAlert($message)
    }

    private func section(caption: String, title: String, totals: Totals) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(caption).foregroundStyle(.secondary)
            Text(title).font(.title2.weight(.semibold))
            HStack(spacing: 12) {
                MetricCard(title: "Einnahmen", cents: totals.income)
                MetricCard(title: "Ausgaben", cents: totals.expense)
                MetricCard(title: "Saldo", cents: totals.balance, colored: true)
            }
        }
    }

    private func load() {
        do {
            month = try model.ledger.totals(year: today.year, month: today.month)
            year = try model.ledger.totals(year: today.year)
        } catch {
            message = error.localizedDescription
        }
    }

    private func backup() {
        do {
            let url = try model.manager.backupNow()
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            message = error.localizedDescription
        }
    }
}
