import SwiftUI
import HBCore

/// Alles, was das Fenster „Überzug" braucht – eine Momentaufnahme des überzogenen Monats
/// plus alle zwölf Monatsdaten (für die Vorschau der Aktionen). Wird überall gleich aus
/// einer `BudgetLine` gebaut (Popup nach der Buchung, Antippen roher Zellen im Budget-UI).
struct OverspendInfo: Identifiable {
    var id: String { "\(category.id)-\(year)-\(month)" }
    let category: BookingCategory
    let year: Int
    let month: Int          // 1...12
    let data: BudgetMonth   // Daten des überzogenen Monats
    let months: [BudgetMonth]

    init(line: BudgetLine, year: Int, month: Int) {
        self.category = line.category
        self.year = year
        self.month = month
        self.data = line.months[month - 1]
        self.months = line.months
    }
}

/// Das Fenster zu einem Überzug – je nach Regeln des Budgets (siehe `BudgetPolicy`):
///
/// - **Auto-Modus** (`carryOverspend` an): der Überzug wird automatisch in die Folgemonate
///   übertragen. Das Fenster bietet den Ausgleich „Jahresbudget erhöhen" (finanziert den
///   Carry, statt die Folgemonate spürbar schrumpfen zu lassen) plus „manuell anpassen" –
///   Verteilen wäre eine Doppelbuchung und bleibt verboten. Im Dezember steht der Überzug:
///   es gibt keine Folgemonate, auf die er übergehen könnte.
/// - **Ohne Auto-Übertrag**: der Überzug lässt sich auf frei wählbare Folgemonate verteilen
///   (Chips je Monat, Schnellwahl „alle" bzw. „die nächsten N") – optional mindert die
///   Anrechnung nicht übertragener Reste früherer Monate den Kürzungsbetrag –, das
///   Jahresbudget erhöhen oder die Monate manuell anpassen (eingebetteter Budget-Editor).
/// - **Übrige-Hinweis** (beide Modi): Ist „Übriges übertragen" aus und gibt es Reste,
///   zeigt das Fenster, was eingeschaltet säße – mit Sprung in den manuellen Editor.
/// - **Dezember** (beide Modi): nichts zu verteilen/übertragen – nur manuell anpassen.
struct OverspendSheet: View {
    let info: OverspendInfo

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var increaseText = ""
    @State private var manualMode = false
    @State private var errorMessage: String?
    @State private var policy = BudgetPolicy.standard
    /// Auf welche Folgemonate (1-basiert) der Überzug verteilt wird – Standard: alle.
    @State private var selectedMonths: Set<Int> = []
    /// Nicht übertragene Reste früherer Monate dürfen den Überzug zuerst finanzieren
    /// (nur angeboten, wenn „Übriges übertragen" aus ist und es überhaupt Reste gibt).
    @State private var offsetUnused = false

    private var overrun: Int { info.data.spent - info.data.available }
    /// Die Folgmonats-Nummern nach dem überzogenen Monat (1-basiert); im Dezember leer.
    private var followMonths: [Int] { Array((info.month + 1)...12) }
    /// Gespeicherte Monatsbeträge der Folgemonate (für Erhöhen-Vorschau und Aktion).
    private var followBudgets: [Int] { Array(info.months[info.month...].map(\.budget)) }
    /// Der Überzug, als würde „Übriges übertragen" eingeschaltet (nur `carryUnused` projiziert) –
    /// mit derselben reinen `rollover`-Rechnung, die auch die Domäne für die Anrechnung nutzt.
    private var projectedOverrun: Int {
        let projected = BudgetService.rollover(
            budget: info.months.map(\.budget), spent: info.months.map(\.spent),
            policy: BudgetPolicy(carryUnused: true, carryOverspend: policy.carryOverspend,
                                 warnOnOverspend: policy.warnOnOverspend))
        return max(0, info.data.spent - projected[info.month - 1].available)
    }
    /// Wie viel des Überzugs nicht übertragene Reste früherer Monate finanzieren können.
    private var offsettableUnused: Int { max(0, overrun - projectedOverrun) }
    /// Der tatsächlich zu verteilende Betrag – mit Anrechnung gemindert um die Reste.
    private var spreadAmount: Int { offsetUnused ? projectedOverrun : overrun }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if manualMode {
                BudgetEditor(category: info.category, year: info.year)
            } else {
                headline
                facts
                offsetHint
                if policy.carryOverspend {
                    automaticNote
                    // Ausgleich statt Reaktion: die Erhöhung finanziert den automatischen Abzug.
                    if !followMonths.isEmpty {
                        increaseSection
                    }
                } else if followMonths.isEmpty {
                    Text(noFollowMonthsNote).font(.callout).foregroundStyle(.secondary)
                } else {
                    actions
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red).font(.callout)
                }
                HStack {
                    // Im Auto-Modus (und immer im Dezember, wo es keine Aktionen gibt) gibt es
                    // sonst keinen Weg zu den Monatsbeträgen – hier ist „manuell anpassen".
                    if policy.carryOverspend || followMonths.isEmpty {
                        Button("Monatsbeträge manuell anpassen") { manualMode = true; errorMessage = nil }
                    }
                    Spacer()
                    Button("Später") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            increaseText = Money.format(overrun, symbol: false)
            selectedMonths = Set(followMonths)
            offsetUnused = false
            policy = (try? model.budgets.policy(categoryID: info.category.id, year: info.year)) ?? .standard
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

    /// Hinweis zu nicht übertragenem Übrigen – nur wenn „Übriges übertragen" aus ist und
    /// es früher wirklich etwas übrig gab. Gerechnet mit derselben reinen
    /// `rollover`-Projektion, die die Domäne für die Anrechnung beim Verteilen nutzt.
    @ViewBuilder private var offsetHint: some View {
        if !policy.carryUnused && offsettableUnused > 0 {
            VStack(alignment: .leading, spacing: 4) {
                Text(projectedOverrun == 0
                     ? "Übriges aus den Vormonaten wird nicht übertragen. Würde „Übriges übertragen“ eingeschaltet, wäre der Überzug vollständig aufgefangen."
                     : "Übriges aus den Vormonaten wird nicht übertragen. Würde „Übriges übertragen“ eingeschaltet, schrumpfte der Überzug auf \(Money.format(projectedOverrun)).")
                Button("Übertrags-Regel ändern") { manualMode = true; errorMessage = nil }
                    .controlSize(.small)
            }
            .font(.callout).foregroundStyle(.secondary)
        }
    }

    /// Auto-Modus: der Überzug wird automatisch übertragen – nur im Dezember bleibt er stehen.
    private var automaticNote: some View {
        Text(followMonths.isEmpty
             ? "Dieses Budget überträgt Überziehungen automatisch – aber \(GermanMonths.names[info.month - 1]) ist der letzte Monat: Es gibt keine Folgemonate, auf die der Überzug übergehen könnte. Er bleibt stehen; ändern lässt er sich nur manuell."
             : "Hinweis: Dieses Budget überträgt Überziehungen automatisch – der Überzug mindert die Folgemonate, ohne dass hier etwas geschehen muss. Über „Jahresbudget erhöhen“ lässt er sich als Ausgleich finanzieren, über „Manuell anpassen“ gezielt ändern.")
            .font(.callout).foregroundStyle(.secondary)
    }

    private var noFollowMonthsNote: String {
        "\(GermanMonths.names[info.month - 1]) ist der letzte Monat im Jahr – es gibt keine Folgemonate, auf die sich der Überzug verteilen oder verschieben liesse. Die Monatsbeträge lassen sich bei Bedarf manuell anpassen."
    }

    // MARK: Aktionen (nur ohne Auto-Übertrag, mit Folgemonaten)

    private var actions: some View {
        VStack(alignment: .leading, spacing: 14) {
            spreadSection
            increaseSection

            // Manuell anpassen (derselbe Editor wie in den Budgets)
            Button {
                manualMode = true
                errorMessage = nil
            } label: {
                Label("Monatsbeträge manuell anpassen", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.plain)
        }
    }

    /// Jahresbudget erhöhen – ohne Auto-Übertrag die direkte Reaktion auf den Überzug,
    /// im Auto-Modus der Ausgleich: die Erhöhung finanziert den automatisch abgezogenen
    /// Überzug in den Folgemonaten, statt dass sie ihn spürbar schrumpfen lassen.
    private var increaseSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Jahresbudget erhöhen um", systemImage: "arrow.up.circle")
                TextField("Betrag (€)", text: $increaseText, prompt: Text("z. B. 50,00"))
                    .frame(width: 110)
                    .onChange(of: increaseText) { _, _ in errorMessage = nil }
                Button("Erhöhen") { apply(.increase) }
            }
            if policy.carryOverspend {
                Text("Ausgleich: Die Erhöhung finanziert den Überzug, der automatisch von den Folgemonaten abgezogen wird.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let cents = try? Money.parse(increaseText), cents > 0 {
                previewGrid(increaseEntries(cents: cents))
            }
        }
    }

    /// Der Überzug verteilen: auf welche Folgemonate, live als Vorschau, dann ausführen.
    private var spreadSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Überzug verteilen", systemImage: "arrow.down.circle")

            // Schnellwahl: alle Folgemonate oder die ersten N (die Chips unten erlauben
            // jede beliebige Auswahl – „alle" und „die nächsten N" sind nur bequeme Mengen).
            HStack(spacing: 12) {
                Button("Alle Folgemonate") { selectedMonths = Set(followMonths); errorMessage = nil }
                    .controlSize(.small)
                Stepper(value: Binding(
                    get: { prefixCount },
                    set: { selectedMonths = Set(followMonths.prefix(max(0, $0))) }
                )) {
                    Text("über die nächsten \(prefixCount) Monate")
                        .font(.callout)
                }
            }

            // Freie Auswahl: ein Chip je Folgemonat.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 4)],
                      alignment: .leading, spacing: 4) {
                ForEach(followMonths, id: \.self) { monthChip($0) }
            }

            // Anrechnung nicht übertragener Reste – nur angeboten, wenn „Übriges übertragen"
            // aus ist und es früher wirklich etwas übrig gab (sonst stecken sie schon im
            // Überzug bzw. gibt es nichts zu rechnen).
            if !policy.carryUnused && offsettableUnused > 0 {
                Toggle("Übriges aus Vormonaten anrechnen (\(Money.format(offsettableUnused)))",
                       isOn: $offsetUnused)
                    .font(.callout)
                    .onChange(of: offsetUnused) { _, _ in errorMessage = nil }
                if offsetUnused {
                    Text(spreadAmount > 0
                         ? "Zu verteilen: \(Money.format(spreadAmount)) von \(Money.format(overrun)) – den Rest decken die Übrigen aus den Vormonaten."
                         : "Die Übrigen aus den Vormonaten decken den Überzug vollständig – kein Monat wird gekürzt.")
                        .font(.callout)
                        .foregroundStyle(spreadAmount > 0 ? Color.secondary : Color.green)
                }
            }

            // Kapazitätswarnung – entfällt, wenn die Anrechnung nichts übrig lässt
            // (das steht dann oben als Erklärung).
            if !(offsetUnused && spreadAmount == 0) && !canSpreadFully {
                Text("Die gewählten Monate nehmen nur \(Money.format(distributable)) von \(Money.format(spreadAmount)) auf – mehr Monate wählen oder das Jahresbudget erhöhen.")
                    .font(.callout).foregroundStyle(.orange)
            }

            Button {
                apply(.spread)
            } label: {
                Text("Überzug verteilen – \(selectedMonths.count == 1 ? "Folgemonat" : "Folgemonate") um zusammen \(Money.format(spreadAmount)) kürzen")
            }
            .disabled(!canSpreadFully)
            .padding(.top, 2)

            previewGrid(spreadEntries)
        }
    }

    /// Wie viele Folgemonate am Stück direkt nach dem überzogenen Monat gewählt sind
    /// (Anzeige des Steppers; die Chips bleiben die Wahrheit über die Auswahl).
    private var prefixCount: Int {
        var count = 0
        for m in followMonths {
            guard selectedMonths.contains(m) else { break }
            count += 1
        }
        return count
    }

    private func monthChip(_ m: Int) -> some View {
        let chosen = selectedMonths.contains(m)
        let chip = Button {
            if chosen { selectedMonths.remove(m) } else { selectedMonths.insert(m) }
            errorMessage = nil
        } label: {
            Text(GermanMonths.short[m - 1])
                .font(.caption)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.small)
        .help(chosen ? "\(GermanMonths.names[m - 1]) wird gekürzt" : "\(GermanMonths.names[m - 1]) bleibt unverändert")
        return Group {
            if chosen {
                chip.buttonStyle(.borderedProminent)
            } else {
                chip.buttonStyle(.bordered)
            }
        }
    }

    /// Was die gewählten Monate höchstens aufnehmen können (`adjust` kürzt nie unter 0);
    /// gemessen am tatsächlich zu verteilenden Betrag (mit Anrechnung).
    private var distributable: Int {
        let capacity = followMonths.filter { selectedMonths.contains($0) }
            .reduce(0) { $0 + info.months[$1 - 1].budget }
        return min(spreadAmount, capacity)
    }

    /// Ohne Betrag gibt es nichts zu verteilen (Anrechnung deckt alles) – der Knopf bleibt aus.
    private var canSpreadFully: Bool {
        !followMonths.isEmpty && spreadAmount > 0 && distributable == spreadAmount
    }

    /// Resultierende Beträge der Verteilung – gerechnet mit derselben `BudgetService.adjust`
    /// wie die Aktion selbst, damit Vorschau und Ergebnis nie auseinanderlaufen. Gewählte
    /// Monate zeigen den gekürzten Wert, ungewählte den unverändert gespeicherten (dezent).
    private var spreadEntries: [(month: Int, value: Int, active: Bool)] {
        let chosen = followMonths.filter { selectedMonths.contains($0) }
        let adjusted = BudgetService.adjust(months: chosen.map({ info.months[$0 - 1].budget }), by: -spreadAmount)
        let newValues = Dictionary(uniqueKeysWithValues: zip(chosen, adjusted))
        return followMonths.map { m in
            (month: m, value: newValues[m] ?? info.months[m - 1].budget, active: newValues[m] != nil)
        }
    }

    /// Resultierende Beträge einer Erhöhung auf allen Folgemonaten (wie die Aktion).
    private func increaseEntries(cents: Int) -> [(month: Int, value: Int, active: Bool)] {
        let adjusted = BudgetService.adjust(months: followBudgets, by: cents)
        return Array(zip(followMonths, adjusted)).map { (month: $0.0, value: $0.1, active: true) }
    }

    /// Kompakte Vorschau: der resultierende Monatsbetrag je Folgemonat.
    private func previewGrid(_ entries: [(month: Int, value: Int, active: Bool)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 2)], alignment: .leading, spacing: 2) {
            ForEach(entries, id: \.month) { entry in
                Text("\(GermanMonths.short[entry.month - 1]): \(Money.format(entry.value, symbol: false)) €")
                    .font(.caption).monospacedDigit()
                    .foregroundStyle(entry.active ? .primary : Color.secondary.opacity(0.55))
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
                // Alle Monate gewählt = das Standard-Szenario; sonst die genaue Auswahl.
                let scope: BudgetService.SpreadScope = selectedMonths == Set(followMonths)
                    ? .allFollowMonths
                    : .months(selectedMonths.sorted())
                resolved = .spreadOverrun(scope: scope, offsetUnused: offsetUnused)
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