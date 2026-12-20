import SwiftUI
import HBCore

private func color(for status: BudgetStatus) -> Color {
    switch status {
    case .ok: return .green
    case .warning: return .orange
    case .over: return .red
    }
}

/// Monats-Budget-Fortschritt als wiederverwendbares Panel: je budgetierter Kategorie eine
/// Zeile mit Fortschrittsbalken (grün unter, orange ab 80 %, rot über dem Budget),
/// „ausgegeben … von …“, übrig/überzogen und Übertrag-Hinweis.
///
/// Reiner Darstellungsbaustein (wie `FlowChart` / `ProgressBarWithTarget`): nimmt einen
/// `BudgetPlan` und einen Monat (1…12) entgegen, lädt nichts und kennt keine Ansichts-Logik –
/// dadurch in jeder Ansicht nutzbar (aktuell als Seitenpanel rechts der Buchungen-Tabelle,
/// jederzeit z. B. auch in der Übersicht).
struct BudgetMonthPanel: View {
    let plan: BudgetPlan
    let month: Int   // 1...12
    /// Zeilen-Auswahl: wenn der Host sie übergibt, ist die ganze Zeile antippbar. Was
    /// Auswählen bedeutet, entscheidet der Host (z. B. eine Tabelle nach dieser Kategorie
    /// filtern); `highlightedCategoryID` markiert die ausgewählte Zeile dezent. Ohne
    /// Übergabe bleibt das Panel reine Anzeige.
    var onSelect: ((BookingCategory) -> Void)?
    /// Kategorie, deren Zeile hervorgehoben wird (z. B. der aktuell gesetzte Filter).
    var highlightedCategoryID: BookingCategory.ID?
    /// Zeilenaktionen: wenn der Host sie übergibt, erscheint je Zeile ein Stift- (bearbeiten)
    /// und Papierkorb-Symbol (entfernen). Das Panel öffnet selbst nichts – der Host entscheidet,
    /// was passiert (Editor-Fenster, Bestätigung …). Ohne Übergabe bleibt es reine Anzeige.
    var onEdit: ((BookingCategory) -> Void)?
    var onRemove: ((BookingCategory) -> Void)?
    /// Wenn der Host ihn übergibt, wird der rote „überzogen“-Text einer Zeile antippbar
    /// (z. B. um das Überzug-Fenster zu öffnen). Genauso wie die anderen Callbacks öffnet
    /// das Panel selbst nichts.
    var onOverspend: ((BookingCategory) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Budgets · \(GermanMonths.names[month - 1]) \(plan.year)")
                .font(.headline)
            if plan.lines.isEmpty {
                Text("Für \(plan.year) sind keine Budgets definiert.")
                    .foregroundStyle(.secondary)
                Text("Über „Kategorie hinzufügen“ in den Budgets legst du budgets an.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(plan.lines) { line in
                            row(line)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text("Verfügbar = Budget des Monats + Übertrag aus den Vormonaten. Welche Beträge übergehen, legt die Übertrags-Regel des Budgets fest (Stift-Symbol in den Budgets). Am 1. Januar beginnt jede Kategorie wieder bei 0.")
                    .font(.footnote).foregroundStyle(.secondary)
                if onSelect != nil {
                    Text("Eine Zeile anklicken filtert die Ansicht nach dieser Kategorie – nochmaliger Klick hebt den Filter auf.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Eine Zeile des Panels: Name und Restbetrag, Balken, Beträge als Unterzeile. Mit
    /// `onSelect` ist die ganze Zeile antippbar (inklusive Balken und Unterzeilen); mit
    /// `onEdit`/`onRemove` stehen rechts die Bearbeiten-/Entfernen-Symbole (wie in der
    /// Jahresansicht der Budgets). Die Zeile zu `highlightedCategoryID` wird hervorgehoben.
    @ViewBuilder
    private func row(_ line: BudgetLine) -> some View {
        if let onSelect {
            rowContent(line)
                .contentShape(Rectangle())
                .onTapGesture { onSelect(line.category) }
                .help("Nach dieser Kategorie filtern")
        } else {
            rowContent(line)
        }
    }

    private func rowContent(_ line: BudgetLine) -> some View {
        let data = line.months[month - 1]
        let highlighted = line.category.id == highlightedCategoryID
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(line.category.name).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if let onOverspend, data.status == .over {
                    Text("überzogen \(Money.format(-data.remaining))")
                        .monospacedDigit()
                        .foregroundStyle(color(for: data.status))
                        .onTapGesture { onOverspend(line.category) }
                        .help("Überzug ansehen und behandeln …")
                } else {
                    Text(data.remaining >= 0 ? "übrig \(Money.format(data.remaining))" : "überzogen \(Money.format(-data.remaining))")
                        .monospacedDigit()
                        .foregroundStyle(color(for: data.status))
                }
                if let onEdit {
                    Button { onEdit(line.category) } label: { Image(systemName: "pencil") }
                        .buttonStyle(.borderless).help("Budget bearbeiten")
                }
                if let onRemove {
                    Button { onRemove(line.category) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Budget in \(plan.year) entfernen")
                }
            }
            ProgressView(value: min(data.fractionUsed, 1))
                .tint(color(for: data.status))
            Text("ausgegeben \(Money.format(data.spent)) von \(Money.format(data.available))")
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if data.carryIn != 0 {
                Text("davon Übertrag \(Money.format(data.carryIn)) · Monatsbudget \(Money.format(data.budget))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else if data.budget > 0 {
                Text("Monatsbudget \(Money.format(data.budget))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? Color.accentColor.opacity(0.15) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
    }
}