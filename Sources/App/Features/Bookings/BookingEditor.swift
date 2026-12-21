import SwiftUI
import HBCore

/// Dialog zum Anlegen oder Bearbeiten einer Buchung.
/// Tippt man eine Beschreibung, schlägt die Kategorisierung (Stichwort-Regeln) eine Kategorie vor –
/// solange man nicht selbst eine gewählt hat.
struct BookingEditor: View {
    let booking: Booking?
    /// Wird nach dem Speichern aufgerufen (Anzeige springt zum Monat der Buchung). Das
    /// zweite Argument meldet, ob der Zielmonat der Kategorie schon VOR dieser Buchung
    /// überzogen war – nur die Buchung, die erst überzieht, soll das Überzug-Fenster
    /// auslösen, nicht jede weitere Buchung in einem bereits überzogenen Monat.
    let onSaved: (BookingDraft, _ monthWasAlreadyOver: Bool) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var kind: Kind
    @State private var date: Date
    @State private var amountText: String
    @State private var currency: Currency
    @State private var rateText: String
    @State private var note: String
    @State private var person: String
    @State private var categoryID: Int64
    @State private var categoryTouched: Bool
    @State private var categories: [BookingCategory] = []
    @State private var knownPersons: [String] = []
    @State private var errorMessage: String?

    init(booking: Booking?, onSaved: @escaping (BookingDraft, Bool) -> Void) {
        self.booking = booking
        self.onSaved = onSaved
        _kind = State(initialValue: booking?.kind ?? .expense)
        _date = State(initialValue: booking?.date.date ?? Date())
        _amountText = State(initialValue: booking.map { Money.format($0.amountCents, symbol: false) } ?? "")
        _currency = State(initialValue: booking?.currency ?? .eur)
        _rateText = State(initialValue: booking.map { $0.currency == .eur ? "" : ExchangeRate.format($0.rate.ppm) } ?? "")
        _note = State(initialValue: booking?.description ?? "")
        _person = State(initialValue: booking?.person ?? "")
        _categoryID = State(initialValue: booking?.categoryID ?? 0)
        _categoryTouched = State(initialValue: booking != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Picker("Art", selection: $kind) {
                    ForEach(Kind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)

                DatePicker("Datum", selection: $date, displayedComponents: .date)

                HStack {
                    TextField("Betrag", text: $amountText, prompt: Text("0,00"))
                    Picker("Währung", selection: $currency) {
                        ForEach(Currency.catalog) { Text($0.code).tag($0) }
                    }
                    .labelsHidden().frame(width: 100)
                }
                if currency != .eur {
                    TextField("Kurs (€ je 1 \(currency.code))", text: $rateText, prompt: Text("z. B. 0,9234"))
                    if let preview = euroPreview {
                        Text("≈ \(preview)").foregroundStyle(.secondary).font(.callout)
                    }
                }

                TextField("Beschreibung", text: $note, prompt: Text("Optional, z. B. REWE Wocheneinkauf"))
                TextField("Wer?", text: $person, prompt: Text("Optional, z. B. Anna"))

                if !personSuggestions.isEmpty {
                    // Bereits verwendete Namen als Vorschläge – Tippen verfeinert die Liste.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(personSuggestions, id: \.self) { name in
                                Button(name) { person = name }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }

                Picker("Kategorie", selection: Binding(
                    get: { categoryID },
                    set: { categoryID = $0; categoryTouched = true }
                )) {
                    ForEach(categories) { category in
                        Text(category.isActive ? category.name : "\(category.name) (deaktiviert)").tag(category.id)
                    }
                }
                if categories.isEmpty {
                    // Neue Datenbanken starten leer – Kategorien legt der Nutzer selbst an
                    // oder übernimmt sie per Import einer bestehenden Datei.
                    Text("Noch keine Kategorien: im Bereich „Kategorien“ anlegen oder eine bestehende "
                        + "Datei importieren („Hilfe ▸ Datenbank importieren“).")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage).foregroundStyle(.red).font(.callout).padding(.horizontal, 20)
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Speichern", action: save).keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
        .frame(width: 440)
        .onAppear { loadCategories(); loadKnownPersons() }
        .onChange(of: kind) { _, _ in
            categoryTouched = false
            loadCategories()
            suggest()
        }
        .onChange(of: note) { _, _ in suggest() }
        .onChange(of: currency) { _, newValue in
            // EUR braucht keinen Kurs. Bei Fremdwährung: vorhandenen Kurs stehen lassen,
            // sonst den letzten bekannten (bzw. später automatisch ermittelten) vorschlagen.
            if newValue == .eur {
                rateText = ""
            } else if rateText.trimmingCharacters(in: .whitespaces).isEmpty,
                      let suggested = model.ledger.suggestedRate(for: newValue, date: CalendarDate(date)) {
                rateText = ExchangeRate.format(suggested.ppm)
            }
        }
    }

    private func loadCategories() {
        do {
            let keep = booking?.categoryID
            // Kategorien sind art-neutral: alle anbieten, unabhängig von der Art.
            categories = try model.ledger.categories(includeInactive: true)
                .filter { $0.isActive || $0.id == keep }
            if !categories.contains(where: { $0.id == categoryID }) {
                categoryID = categories.first?.id ?? 0
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadKnownPersons() {
        knownPersons = (try? model.ledger.knownPersons()) ?? []
    }

    /// Ohne Eingabe: die gebräuchlichsten Namen. Mit Eingabe: nur noch die, die damit anfangen.
    private var personSuggestions: [String] {
        let typed = person.trimmingCharacters(in: .whitespaces).lowercased()
        return knownPersons
            .filter { typed.isEmpty || $0.lowercased().hasPrefix(typed) }
            .filter { $0.caseInsensitiveCompare(person) != .orderedSame }
            .prefix(6)
            .map { $0 }
    }

    private func suggest() {
        guard !categoryTouched else { return }
        if let suggestion = try? model.ledger.suggestCategory(description: note),
           categories.contains(where: { $0.id == suggestion }) {
            categoryID = suggestion
        }
    }

    /// Live-Vorschau: Betrag × Kurs in Euro, solange beide Eingaben gültig sind.
    private var euroPreview: String? {
        guard currency != .eur,
              let cents = try? Money.parse(amountText),
              let rate = try? ExchangeRate.parse(rateText) else { return nil }
        return Money.format(rate.euroCents(from: cents))
    }

    private func save() {
        do {
            var rate: ExchangeRate?
            if currency != .eur {
                let text = rateText.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { rate = try ExchangeRate.parse(text) }   // fehlt der Kurs, meldet der Service den Fehler
            }
            let draft = BookingDraft(id: booking?.id, date: CalendarDate(date), amountCents: try Money.parse(amountText),
                                     kind: kind, categoryID: categoryID, description: note, person: person,
                                     currency: currency, rate: rate)
            // War der Zielmonat schon überzogen, bevor diese Buchung gespeichert wird?
            // (Die alte Buchung zählt dabei noch mit – das ist der Zustand VOR dem Speichern.)
            // Nur wenn JA: das Überzug-Fenster darf später ausgelöst werden.
            let monthWasAlreadyOver = draft.kind == .expense && categoryID > 0
                && (try? model.budgets.overspentMonth(categoryID: categoryID,
                                                      year: draft.date.year, month: draft.date.month)) != nil
            try model.ledger.save(draft)
            model.didChange()
            onSaved(draft, monthWasAlreadyOver)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
