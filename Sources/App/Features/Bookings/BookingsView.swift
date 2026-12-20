import SwiftUI
import HBCore

private struct EditorRequest: Identifiable {
    let id = UUID()
    let booking: Booking?
}

/// Buchungen eines Monats: anzeigen, hinzufügen, bearbeiten (Doppelklick), in den Papierkorb legen.
/// Ein gemeinsames Filter-Menü für Art und Kategorie verkleinert die Liste – angeboten werden
/// nur Kategorien mit Buchungen im gewählten Monat, die Summen im Footer folgen den Filtern. Rechts daneben zeigt ein Seitenpanel (`BudgetMonthPanel`) den Monats-Budget-Fortschritt
/// des gewählten Monats – ein- und ausblendbar, die Einstellung wird gemerkt. Über Stift und
/// Papierkorb je Zeile lässt sich das Budget auch von hier aus bearbeiten oder entfernen
/// (dasselbe Editor-Fenster wie in den Budgets).
struct BookingsView: View {
    @Environment(AppModel.self) private var model
    @State private var year = CalendarDate.today.year
    @State private var month = CalendarDate.today.month
    @State private var kindFilter: Kind?
    @State private var categoryFilter: BookingCategory.ID?
    @State private var showTrash = false
    @AppStorage("showBudgetSidePanel") private var showBudgetSidePanel = true
    @State private var years: [Int] = [CalendarDate.today.year]
    @State private var bookings: [Booking] = []
    @State private var categories: [BookingCategory] = []
    @State private var totals = Totals()
    @State private var budgetPlan = BudgetPlan(year: CalendarDate.today.year, lines: [])
    @State private var selection: Booking.ID?
    @State private var editor: EditorRequest?
    @State private var editingBudget: BookingCategory?
    @State private var removingBudget: BookingCategory?
    @State private var overspend: OverspendInfo?
    @State private var message: String?

    var body: some View {
        VStack(spacing: 10) {
            header
            HStack(spacing: 0) {
                VStack(spacing: 10) {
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !showTrash && showBudgetSidePanel {
                    Divider().padding(.horizontal, 12)
                    sidePanel
                }
            }
        }
        .padding()
        .navigationTitle("Buchungen")
        .task(id: model.revision) { load() }
        .onChange(of: year) { _, _ in load() }
        .onChange(of: month) { _, _ in load() }
        .onChange(of: kindFilter) { _, _ in load() }
        .onChange(of: categoryFilter) { _, _ in load() }
        .onChange(of: showTrash) { _, _ in load() }
        .sheet(item: $editor) { request in
            BookingEditor(booking: request.booking) { saved, monthWasAlreadyOver in
                year = saved.date.year
                month = saved.date.month
                checkOverspend(saved, monthWasAlreadyOver: monthWasAlreadyOver)
            }
        }
        .sheet(item: $overspend) { info in
            OverspendSheet(info: info)
        }
        .sheet(item: $editingBudget) { category in
            BudgetEditor(category: category, year: year)
        }
        .confirmationDialog("Budget „\(removingBudget?.name ?? "")“ für \(year) entfernen?",
                            isPresented: Binding(get: { removingBudget != nil },
                                                 set: { if !$0 { removingBudget = nil } }),
                            titleVisibility: .visible) {
            Button("Entfernen", role: .destructive) { removeBudget() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Monatsbeträge entfallen in \(year). Budgets in anderen Jahren bleiben erhalten.")
        }
        .errorAlert($message)
    }

    /// Nach einer gespeicherten Buchung: Hat GENAU DIESE den Monat überzogen (er war
    /// vorher nicht überzogen), öffnet das Überzug-Fenster (je Budget abschaltbar via
    /// `warnOnOverspend`, siehe Budget-Editor). Buchungen in einem schon überzogenen
    /// Monat lösen nichts erneut aus – das Fenster gibt es jederzeit über das Budget-UI
    /// wieder (siehe `openOverspend`). Erscheint einen Takt später, damit das
    /// Editor-Fenster sich zuerst schließen kann.
    private func checkOverspend(_ saved: BookingDraft, monthWasAlreadyOver: Bool) {
        guard saved.kind == .expense, !monthWasAlreadyOver else { return }
        do {
            guard let line = try model.budgets.overspendWarning(categoryID: saved.categoryID,
                                                                year: saved.date.year,
                                                                month: saved.date.month) else { return }
            let info = OverspendInfo(line: line, year: saved.date.year, month: saved.date.month)
            DispatchQueue.main.async { overspend = info }
        } catch {
            message = error.localizedDescription
        }
    }

    /// Öffnet das Überzug-Fenster für eine Kategorie/manuellen Einstieg aus dem
    /// Budget-UI (rote Zelle im Jahresraster, „überzogen“-Text im Seitenpanel).
    /// Bewusst unabhängig von `warnOnOverspend` – die Regel steuert nur das automatische
    /// Popup nach Buchungen, das manuelle Nachreichen bleibt immer möglich.
    private func openOverspend(categoryID: Int64, month: Int) {
        do {
            guard let line = budgetPlan.lines.first(where: { $0.category.id == categoryID }),
                  line.months[month - 1].status == .over else { return }
            overspend = OverspendInfo(line: line, year: year, month: month)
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
                filterMenu
                Button { showBudgetSidePanel.toggle() } label: {
                    Image(systemName: "sidebar.right")
                }
                .help(showBudgetSidePanel ? "Budget-Panel ausblenden" : "Budget-Panel einblenden")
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

    /// Gemeinsamer Filter für Art und Kategorie in einem Menü (erspart Platz in der
    /// Kopfzeile): oben „Alle Kategorien", darunter als eine einfache Liste die beiden
    /// Arten mit ihren Kategorien – angeboten werden nur Kategorien, die im gewählten
    /// Monat Buchungen haben. Jeder Eintrag setzt den Filter allein (die Art oder eine
    /// Kategorie); die Summen im Footer folgen. Der Filter gilt nur für die Sitzung.
    private var filterMenu: some View {
        Menu {
            filterOption("Alle Kategorien", active: kindFilter == nil && categoryFilter == nil) {
                kindFilter = nil
                categoryFilter = nil
            }
            filterOption(Kind.income.pluralLabel, active: kindFilter == .income && categoryFilter == nil) {
                kindFilter = .income
                categoryFilter = nil
            }
            categoryOptions(.income)
            filterOption(Kind.expense.pluralLabel, active: kindFilter == .expense && categoryFilter == nil) {
                kindFilter = .expense
                categoryFilter = nil
            }
            categoryOptions(.expense)
        } label: {
            Label(filterSummary, systemImage: "line.3.horizontal.decrease.circle")
                .lineLimit(1).truncationMode(.tail)
        }
        .frame(width: 180)
        .help("Nach Art und Kategorie filtern")
    }

    /// Ein Eintrag im Filter-Menü: Häkchen bei der aktiven Auswahl, sonst normaler Text.
    private func filterOption(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if active {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    /// Die Kategorien einer Art, die im gewählten Monat Buchungen haben.
    private func categoryOptions(_ kind: Kind) -> some View {
        ForEach(categories.filter { $0.kind == kind }) { category in
            filterOption(category.name, active: categoryFilter == category.id) {
                kindFilter = nil
                categoryFilter = category.id
            }
        }
    }

    /// Beschriftung des Filter-Menü-Knopfs: der Kategoriename bei einer gewählten
    /// Kategorie, sonst die Art („Einnahmen", „Ausgaben") oder „Alle Kategorien".
    private var filterSummary: String {
        if let categoryFilter, let name = categories.first(where: { $0.id == categoryFilter })?.name {
            return name
        }
        return kindFilter?.pluralLabel ?? "Alle Kategorien"
    }

    /// Budget-Seitenpanel rechts der Tabelle: Monats-Fortschritt der definierten Budgets
    /// für das gewählte Jahr/Monat. Eigene scrollende Karte, damit die Tabelle lesbar bleibt.
    /// Klick auf eine Zeile setzt den Kategorie-Filter der Tabelle (Toggle: nochmaliger Klick
    /// hebt ihn auf); die gefilterte Kategorie wird im Panel hervorgehoben. Stift/Papierkorb
    /// je Zeile öffnen denselben Budget-Editor bzw. die Entfernen-Frage wie in den Budgets;
    /// der rote „überzogen“-Text öffnet das Überzug-Fenster – das Panel selbst kennt keine
    /// Fenster, nur die Callbacks hier.
    private var sidePanel: some View {
        BudgetMonthPanel(plan: budgetPlan, month: month,
                         onSelect: { category in
                             if categoryFilter == category.id {
                                 categoryFilter = nil
                             } else {
                                 kindFilter = nil
                                 categoryFilter = category.id
                             }
                         },
                         highlightedCategoryID: categoryFilter,
                         onEdit: { category in editingBudget = category },
                         onRemove: { category in removingBudget = category },
                         onOverspend: { category in openOverspend(categoryID: category.id, month: month) })
            .frame(width: 300)
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private func load() {
        do {
            years = try model.ledger.years()
            if !years.contains(year) { years.append(year); years.sort(by: >) }
            if showTrash {
                bookings = try model.ledger.trashedBookings()
                totals = Totals()
            } else {
                let monthBookings = try model.ledger.bookings(year: year, month: month)
                // Das Filter-Menü bietet nur Kategorien, die im gewählten Monat
                // Buchungen haben – beide Arten, unabhängig vom aktuellen Filter.
                let presentIDs = Set(monthBookings.map(\.categoryID))
                categories = try model.ledger.categories(includeInactive: true).filter { presentIDs.contains($0.id) }
                // Existiert die gefilterte Kategorie in diesem Monat nicht (mehr), gilt wieder „Alle“.
                if let categoryFilter, !presentIDs.contains(categoryFilter) {
                    self.categoryFilter = nil
                }
                bookings = monthBookings.filter { booking in
                    (kindFilter == nil || booking.kind == kindFilter) &&
                    (categoryFilter == nil || booking.categoryID == categoryFilter)
                }
                totals = try model.ledger.totals(year: year, month: month, kind: kindFilter, categoryID: categoryFilter)
                budgetPlan = try model.budgets.plan(year: year)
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

    /// Entfernt das Budget einer Kategorie für das gewählte Jahr (andere Jahre bleiben
    /// unberührt) – wie in den Budgets; danach laden alle Ansichten neu.
    private func removeBudget() {
        guard let category = removingBudget else { return }
        do {
            try model.budgets.removeBudget(categoryID: category.id, year: year)
            model.didChange()
        } catch {
            message = error.localizedDescription
        }
        removingBudget = nil
    }
}
