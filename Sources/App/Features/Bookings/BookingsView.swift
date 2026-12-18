import SwiftUI
import HBCore

private struct EditorRequest: Identifiable {
    let id = UUID()
    let booking: Booking?
}

/// Buchungen eines Monats: anzeigen, hinzufügen, bearbeiten (Doppelklick), in den Papierkorb legen.
struct BookingsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = CalendarDate.today.year
    @State private var month = CalendarDate.today.month
    @State private var kindFilter: Kind?
    @State private var showTrash = false
    @State private var years: [Int] = [CalendarDate.today.year]
    @State private var bookings: [Booking] = []
    @State private var totals = Totals()
    @State private var selection: Booking.ID?
    @State private var editor: EditorRequest?
    @State private var overspend: OverspendInfo?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 10) {
            header
            Table(bookings, selection: $selection) {
                TableColumn("Datum") { booking in Text(booking.date.germanString) }
                    .width(min: 90, ideal: 100, max: 120)
                TableColumn("Art") { booking in Text(booking.kind.label) }
                    .width(min: 70, ideal: 80, max: 100)
                TableColumn("Kategorie") { booking in Text(booking.categoryName) }
                TableColumn("Wer?") { booking in Text(booking.person) }
                    .width(min: 70, ideal: 100, max: 150)
                TableColumn("Beschreibung") { booking in Text(booking.description) }
                TableColumn("Betrag") { booking in MoneyText(cents: booking.amountCents, currency: booking.currency) }
                    .width(min: 100, ideal: 120, max: 160)
                TableColumn("in €") { booking in
                    // Umrechnung nur bei Fremdwährung; EUR steht schon in Euro.
                    // (Bedingte Spalten bräuchten macOS 14.4 – das Paket zielt auf 14.0.)
                    if booking.currency == .eur {
                        Text("–").foregroundStyle(.tertiary)
                    } else {
                        MoneyText(cents: booking.euroCents)
                    }
                }
                .width(min: 80, ideal: 100, max: 130)
            }
            .contextMenu(forSelectionType: Booking.ID.self) { ids in
                if let id = ids.first, let booking = bookings.first(where: { $0.id == id }) {
                    if showTrash {
                        Button("Wiederherstellen") { restore(booking) }
                    } else {
                        Button("Bearbeiten") { editor = EditorRequest(booking: booking) }
                        Button("In den Papierkorb") { trash(booking) }
                    }
                }
            } primaryAction: { ids in
                if !showTrash, let id = ids.first, let booking = bookings.first(where: { $0.id == id }) {
                    editor = EditorRequest(booking: booking)
                }
            }
            footer
        }
        .padding()
        .navigationTitle("Buchungen")
        .task(id: model.revision) { load() }
        .onChange(of: year) { _, _ in load() }
        .onChange(of: month) { _, _ in load() }
        .onChange(of: kindFilter) { _, _ in load() }
        .onChange(of: showTrash) { _, _ in load() }
        .sheet(item: $editor) { request in
            BookingEditor(booking: request.booking) { saved in
                year = saved.date.year
                month = saved.date.month
                checkOverspend(saved)
            }
        }
        .sheet(item: $overspend) { info in
            OverspendSheet(info: info)
        }
        .errorAlert($message)
    }

    /// Nach jeder gespeicherten Buchung: liegt die Kategorie über Budget, öffnet das
    /// Fenster „Wie soll mit dem Überzug umgegangen werden?“ (je Budget abschaltbar,
    /// siehe Budget-Editor). Erscheint einen Takt später, damit das Editor-Fenster
    /// sich zuerst schließen kann.
    private func checkOverspend(_ saved: BookingDraft) {
        guard saved.kind == .expense else { return }
        do {
            guard let line = try model.budgets.overspendWarning(categoryID: saved.categoryID,
                                                                year: saved.date.year,
                                                                month: saved.date.month) else { return }
            let info = OverspendInfo(category: line.category, year: saved.date.year, month: saved.date.month,
                                     data: line.months[saved.date.month - 1], months: line.months)
            DispatchQueue.main.async { overspend = info }
        } catch {
            message = error.localizedDescription
        }
    }

    private var header: some View {
        HStack {
            Picker("Ansicht", selection: $showTrash) {
                Text("Buchungen").tag(false)
                Text("Papierkorb").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 200)

            if !showTrash {
                Picker("Jahr", selection: $year) {
                    ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                }
                .frame(width: 130)
                Picker("Monat", selection: $month) {
                    ForEach(1...12, id: \.self) { Text(GermanMonths.names[$0 - 1]).tag($0) }
                }
                .frame(width: 180)
                Picker("Art", selection: $kindFilter) {
                    Text("Alle").tag(Kind?.none)
                    Text("Einnahmen").tag(Kind?.some(.income))
                    Text("Ausgaben").tag(Kind?.some(.expense))
                }
                .frame(width: 170)
            }
            Spacer()
            if showTrash {
                Button("Wiederherstellen") {
                    if let booking = bookings.first(where: { $0.id == selection }) { restore(booking) }
                }
                .disabled(selection == nil)
            } else {
                Button("Bearbeiten") {
                    if let booking = bookings.first(where: { $0.id == selection }) { editor = EditorRequest(booking: booking) }
                }
                .disabled(selection == nil)
                Button("In den Papierkorb") {
                    if let booking = bookings.first(where: { $0.id == selection }) { trash(booking) }
                }
                .disabled(selection == nil)
                Button("+ Buchung") { editor = EditorRequest(booking: nil) }
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
    }

    private var footer: some View {
        HStack {
            if showTrash {
                Text("\(bookings.count) Buchungen im Papierkorb – sie zählen in keiner Statistik.")
            } else {
                Text("\(bookings.count) Buchungen · Einnahmen \(Money.format(totals.income)) · Ausgaben \(Money.format(totals.expense)) · Saldo \(Money.format(totals.balance))")
            }
            Spacer()
        }
        .font(.callout).foregroundStyle(.secondary)
    }

    private func load() {
        do {
            years = try model.ledger.years()
            if !years.contains(year) { years.append(year); years.sort(by: >) }
            if showTrash {
                bookings = try model.ledger.trashedBookings()
                totals = Totals()
            } else {
                bookings = try model.ledger.bookings(year: year, month: month, kind: kindFilter)
                totals = try model.ledger.totals(year: year, month: month)
            }
            if let current = selection, !bookings.contains(where: { $0.id == current }) { selection = nil }
        } catch {
            message = error.localizedDescription
        }
    }

    private func trash(_ booking: Booking) {
        do {
            try model.ledger.moveToTrash(id: booking.id)
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
    }

    private func restore(_ booking: Booking) {
        do {
            try model.ledger.restoreFromTrash(id: booking.id)
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
    }
}
