import SwiftUI
import HBCore

/// Kachel mit Überschrift und Betrag.
struct MetricCard: View {
    let title: String
    let cents: Int
    var colored = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(Money.format(cents))
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(colored ? (cents < 0 ? Color.red : Color.primary) : Color.primary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }
}

extension View {
    /// Zeigt eine Fehlermeldung als Hinweisfenster, solange `message` gesetzt ist.
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert("Fehler", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

/// Kleines Eingabefenster mit einem Textfeld (Name, Stichwort …).
struct PromptSheet: View {
    let title: String
    let label: String
    var initial = ""
    var submitTitle = "OK"
    /// Wirft einen Fehler, wenn die Eingabe nicht gespeichert werden kann; das Fenster bleibt dann offen.
    let onSubmit: (String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            Text(label).foregroundStyle(.secondary)
            TextField("", text: $text).onSubmit(submit)
            if let errorMessage { Text(errorMessage).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(submitTitle, action: submit).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { text = initial }
    }

    private func submit() {
        do {
            try onSubmit(text)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Fortschrittsbalken mit Soll-Marke: gefüllt mit dem verbrauchten Anteil, eine Linie
/// markiert den planmäßigen Anteil bis hierhin. Grün, solange nicht über der Marke,
/// rot darüber; daneben klein „gebraucht % | Soll %“. Reine Anzeige – die Werte kommen
/// aus der Domäne (z. B. `BudgetProgress`), damit andere Ansichten den Baustein wiederverwenden können.
struct ProgressBarWithTarget: View {
    /// Verbrauchter Anteil (darf über 1 liegen; die Füllung wird bei 100 % gekappt).
    let usedFraction: Double
    /// Planmäßiger Anteil bis zum aktuellen Zeitpunkt (Soll-Marke, 0 … 1).
    let targetFraction: Double
    /// Noch nichts vergangen (zukünftiges Jahr): leerer grauer Balken mit „0 % | 0 %“.
    var idle = false

    var body: some View {
        HStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(fillColor)
                        .frame(width: geo.size.width * fillFraction)
                    Rectangle()
                        .fill(.primary.opacity(0.55))
                        .frame(width: 2)
                        .offset(x: geo.size.width * markerFraction)
                }
            }
            .frame(height: 6)
            Text(idle ? "0 % | 0 %"
                      : "\(Int((usedFraction * 100).rounded())) % | \(Int((targetFraction * 100).rounded())) %")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(idle ? Color.secondary : (overTarget ? Color.red : Color.secondary))
        }
    }

    private var overTarget: Bool { usedFraction > targetFraction }
    private var fillFraction: Double { min(max(usedFraction, 0), 1) }
    private var markerFraction: Double { min(max(targetFraction, 0), 1) }
    private var fillColor: Color {
        if idle { return Color.secondary.opacity(0.4) }
        return overTarget ? .red : .green
    }
}

/// Betrag, rechtsbündig, mit gleich breiten Ziffern. `currency` nil = Euro.
struct MoneyText: View {
    let cents: Int
    var currency: Currency? = nil
    var dashForZero = false

    var body: some View {
        Text(dashForZero && cents == 0 ? "–" : formatted)
            .monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var formatted: String {
        if let currency { return Money.format(cents, currency: currency) }
        return Money.format(cents)
    }
}
