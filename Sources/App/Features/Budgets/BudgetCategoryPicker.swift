import SwiftUI
import HBCore

/// Auswahl von Ausgaben-Kategorien, die ein Budget für ein Jahr bekommen sollen.
/// Die Monatsbeträge werden aus dem Vorjahr übernommen (falls vorhanden), sonst mit 0 gestartet.
/// Kategorien mit Ausgaben ohne Budget sind voraussgewählt.
struct BudgetCategoryPicker: View {
    let year: Int
    /// Alle Ausgaben-Kategorien ohne Budget in `year`.
    let candidates: [BookingCategory]
    /// Kategorien, die voraussgewählt geöffnet wird (z. B. Kategorien mit Ausgaben).
    let preselected: Set<Int64>

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<Int64>()
    @State private var errorMessage: String?
    @State private var carryUnused = BudgetPolicy.standard.carryUnused
    @State private var carryOverspend = BudgetPolicy.standard.carryOverspend
    @State private var warnOnOverspend = BudgetPolicy.standard.warnOnOverspend

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Kategorien zum Budget \(year) hinzufügen").font(.headline)
            Text("Die Monatsbeträge werden aus \(year - 1) übernommen, falls vorhanden – sonst mit 0 gestartet und per Stift anpassbar.")
                .font(.callout).foregroundStyle(.secondary)
            if candidates.isEmpty {
                Text("Alle Ausgaben-Kategorien haben bereits ein Budget in \(year).")
                    .foregroundStyle(.secondary)
            } else {
                List(selection: $selected) {
                    ForEach(candidates) { category in
                        HStack {
                            Text(category.name)
                            if !category.isActive {
                                Text("(inaktiv)").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        .tag(category.id)
                    }
                }
                .frame(minHeight: 220, maxHeight: 360)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Übertrags-Regeln für die neuen Budgets").font(.callout)
                Toggle("Übriges auf den Folgemonat übertragen", isOn: $carryUnused)
                Toggle("Überziehungen auf den Folgemonate übertragen", isOn: $carryOverspend)
                Toggle("Warnen, wenn ein Monat überzogen wird", isOn: $warnOnOverspend)
            }
            .toggleStyle(.checkbox)
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Text(selected.count == 1 ? "1 Kategorie" : "\(selected.count) Kategorien")
                    .foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Hinzufügen", action: add).keyboardShortcut(.defaultAction)
                    .disabled(selected.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { selected = preselected }
    }

    private func add() {
        do {
            try model.budgets.addBudgets(categoryIDs: Array(selected), year: year, seedFromYear: year - 1,
                                         policy: BudgetPolicy(carryUnused: carryUnused,
                                                              carryOverspend: carryOverspend,
                                                              warnOnOverspend: warnOnOverspend))
            model.didChange()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}