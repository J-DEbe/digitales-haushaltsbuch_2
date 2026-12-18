import SwiftUI
import HBCore

/// Alles, was das Fenster „Überzug" braucht – eine Momentaufnahme des überzogenen Monats
/// plus alle zwölf Monatsdaten (für die Vorschau der Aktion).
struct OverspendInfo: Identifiable {
    var id: String { "\(category.id)-\(year)-\(month)" }
    let category: BookingCategory
    let year: Int
    let month: Int          // 1...12
    let data: BudgetMonth   // Daten des überzogenen Monats
    let months: [BudgetMonth]
}

/// Fenster nach einer Buchung, die einen Monat überzogen hat: Der Überzug wird gleichmäßig
/// auf die Folgemonate verteilt, das Jahresbudget erhöht oder die Monate manuell angepasst.
/// Angewendet wird nur auf die Monatsbeträge NACH dem überzogenen Monat; die Übertrags-
/// Regeln des Budgets lassen sich hier ebenfalls ändern (eingebetteter Budget-Editor).
struct OverspendSheet: View {
    let info: OverspendInfo

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var increaseText = ""
    @State private var manualMode = false
    @State private var errorMessage: String?

    private var overrun: Int { info.data.spent - info.data.available }

    /// Gespeicherte Monatsbeträge der Folgemonate (für Vorschau und Aktion).
    private var followMonths: [Int] { Array(info.months[info.month...].map(\.budget)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if manualMode {
                BudgetEditor(category: info.category, year: info.year)
            } else {
                headline
                facts
                actions
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red).font(.callout)
                }
                HStack {
                    Spacer()
                    Button("Später") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            increaseText = Money.format(overrun, symbol: false)
            if manualMode { errorMessage = nil }
        }
    }

    private var headline: some View {
        Text("„\(info.category.name)“ ist \(GermanMonths.names[info.month - 1]) \(info.year) überzogen")
            .font(.headline)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Verfügbar: \(Money.format(info.data.available)) · Ausgegeben: \(Money.format(info.data.spent))")
            Text("Überzug: \(Money.format(overrun))").foregroundStyle(.red)
        }
        .font(.callout)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 1) Überzug verteilen
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    apply(.spread)
                } label: {
                    Label("Überzug verteilen – Folgemonate je um \(Money.format(perMonth(shrunkBy: overrun))) kürzen",
                          systemImage: "arrow.down.circle")
                }
                .buttonStyle(.plain)
                preview(of: BudgetService.adjust(months: followMonths, by: -overrun))
            }

            // 2) Jahresbudget erhöhen
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Jahresbudget erhöhen um", systemImage: "arrow.up.circle")
                    TextField("Betrag (€)", text: $increaseText, prompt: Text("z. B. 50,00"))
                        .frame(width: 110)
                        .onChange(of: increaseText) { _, _ in errorMessage = nil }
                    Button("Erhöhen") {
                        apply(.increase)
                    }
                }
                if let cents = try? Money.parse(increaseText), cents > 0 {
                    preview(of: BudgetService.adjust(months: followMonths, by: cents))
                }
            }

            // 3) Manuell anpassen (derselbe Editor wie in den Budgets)
            Button {
                manualMode = true
                errorMessage = nil
            } label: {
                Label("Monatsbeträge manuell anpassen", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.plain)

            if let policy = try? model.budgets.policy(categoryID: info.category.id, year: info.year),
               policy.carryOverspend {
                Text("Hinweis: Dieses Budget überträgt Überziehungen automatisch – die Folgemonate werden dadurch zusätzlich gekürzt; die Aktionen oben ändern die gespeicherten Monatsbeträge obendrauf.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    /// Monatlicher Anteil eines Betrages auf die Folgemonate (nur für die Anzeige).
    private func perMonth(shrunkBy amount: Int) -> Int {
        followMonths.isEmpty ? 0 : amount / followMonths.count
    }

    /// Kompakte Vorschau: der resultierende Monatsbetrag je Folgemonat.
    private func preview(of adjusted: [Int]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 2)], alignment: .leading, spacing: 2) {
            ForEach(Array(followMonths.enumerated()), id: \.offset) { index, _ in
                let position = index + info.month   // 0-basierter Index der Monatsliste
                Text("\(GermanMonths.names[position]): \(Money.format(adjusted[index], symbol: false)) €")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.leading, 22)
    }

    private enum Intent { case spread, increase }

    private func apply(_ intent: Intent) {
        do {
            let resolved: BudgetService.OverspendAction
            switch intent {
            case .spread:
                resolved = .spreadOverrun
            case .increase:
                let cents = try Money.parse(increaseText)
                guard cents > 0 else { throw LedgerError.invalid("Bitte einen Betrag über 0 angeben.") }
                resolved = .increaseYearly(cents: cents)
            }
            try model.budgets.applyOverspend(categoryID: info.category.id, year: info.year,
                                             month: info.month, action: resolved)
            model.didChange()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}