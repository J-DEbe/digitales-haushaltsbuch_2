import SwiftUI
import HBCore

/// Budget einer Kategorie für ein Jahr bearbeiten: entweder zwölf Monatswerte einzeln
/// oder einen Jahresbetrag eintragen und gleichmäßig verteilen lassen.
struct BudgetEditor: View {
    let category: BookingCategory
    let year: Int

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var monthTexts: [String] = Array(repeating: "", count: 12)
    @State private var yearlyText = ""
    @State private var errorMessage: String?
    @State private var carryUnused = BudgetPolicy.standard.carryUnused
    @State private var carryOverspend = BudgetPolicy.standard.carryOverspend
    @State private var warnOnOverspend = BudgetPolicy.standard.warnOnOverspend

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Budget „\(category.name)“ \(String(year))").font(.headline).padding([.top, .horizontal], 20)
            Form {
                Section("Jahresbetrag gleichmäßig verteilen") {
                    HStack {
                        TextField("Jahresbetrag (€)", text: $yearlyText, prompt: Text("z. B. 1.200,00"))
                        Button("Verteilen", action: distribute)
                    }
                }
                Section("Monatsbeträge (€)") {
                    ForEach(0..<12, id: \.self) { index in
                        TextField(GermanMonths.names[index], text: $monthTexts[index], prompt: Text("0,00"))
                    }
                }
                Section("Übertrags-Regeln") {
                    Toggle("Übriges auf den Folgemonat übertragen", isOn: $carryUnused)
                    Toggle("Überziehungen auf den Folgemonate übertragen", isOn: $carryOverspend)
                    Toggle("Warnen, wenn ein Monat überzogen wird", isOn: $warnOnOverspend)
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red).font(.callout).padding(.horizontal, 20)
            }
            HStack {
                Text("Summe: \(Money.format(currentSum))").foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern", action: save).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 440, height: 720)
        .onAppear(perform: load)
    }

    private var currentSum: Int {
        monthTexts.reduce(0) { $0 + ((try? Money.parse($1.isEmpty ? "0" : $1)) ?? 0) }
    }

    private func load() {
        do {
            let months = try model.budgets.monthlyBudget(categoryID: category.id, year: year)
            monthTexts = months.map { $0 == 0 ? "" : Money.format($0, symbol: false) }
            let policy = try model.budgets.policy(categoryID: category.id, year: year)
            carryUnused = policy.carryUnused
            carryOverspend = policy.carryOverspend
            warnOnOverspend = policy.warnOnOverspend
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func distribute() {
        do {
            let yearly = try Money.parse(yearlyText)
            guard yearly >= 0 else { throw LedgerError.invalid("Der Jahresbetrag darf nicht negativ sein.") }
            monthTexts = BudgetService.split(yearlyCents: yearly).map { Money.format($0, symbol: false) }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() {
        do {
            let cents = try monthTexts.map { try Money.parse($0.isEmpty ? "0" : $0) }
            try model.budgets.setBudget(categoryID: category.id, year: year, monthlyCents: cents)
            try model.budgets.setPolicy(categoryID: category.id, year: year,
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
