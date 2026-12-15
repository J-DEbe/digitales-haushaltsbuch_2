import SwiftUI
import HBCore

/// Dialog zum Anlegen oder Bearbeiten einer Buchung.
/// Tippt man eine Beschreibung, schlägt die Kategorisierung (Stichwort-Regeln) eine Kategorie vor –
/// solange man nicht selbst eine gewählt hat.
struct BookingEditor: View {
    let booking: Booking?
    /// Wird nach dem Speichern mit der gespeicherten Buchung aufgerufen (Anzeige springt zu ihrem Monat).
    let onSaved: (BookingDraft) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var kind: Kind
    @State private var date: Date
    @State private var amountText: String
    @State private var note: String
    @State private var person: String
    @State private var categoryID: Int64
    @State private var categoryTouched: Bool
    @State private var categories: [BookingCategory] = []
    @State private var knownPersons: [String] = []
    @State private var errorMessage: String?

    init(booking: Booking?, onSaved: @escaping (BookingDraft) -> Void) {
        self.booking = booking
        self.onSaved = onSaved
        _kind = State(initialValue: booking?.kind ?? .expense)
        _date = State(initialValue: booking?.date.date ?? Date())
        _amountText = State(initialValue: booking.map { Money.format($0.amountCents, symbol: false) } ?? "")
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
                TextField("Betrag (€)", text: $amountText, prompt: Text("0,00"))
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
    }

    private func loadCategories() {
        do {
            let keep = booking?.categoryID
            categories = try model.ledger.categories(kind: kind, includeInactive: true)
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
        if let suggestion = try? model.ledger.suggestCategory(description: note, kind: kind),
           categories.contains(where: { $0.id == suggestion }) {
            categoryID = suggestion
        }
    }

    private func save() {
        do {
            let draft = BookingDraft(id: booking?.id, date: CalendarDate(date), amountCents: try Money.parse(amountText),
                                     kind: kind, categoryID: categoryID, description: note, person: person)
            try model.ledger.save(draft)
            model.didChange()
            onSaved(draft)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
