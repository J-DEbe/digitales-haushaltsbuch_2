import Foundation

/// Fachregeln für Kategorien, Buchungen, Summen und die Jahresauswertung.
/// Die Oberfläche spricht nur mit diesem Service – nie direkt mit der Datenbank.
public final class LedgerService {
    private let repository: LedgerRepository
    private let ruleRepository: RuleRepository
    /// Fürs Umhängen von Budgets beim Löschen einer Kategorie.
    private let budgetRepository: BudgetRepository
    private let strategy: CategorizationStrategy
    /// Optionale Quelle für automatische Kurse (z. B. Abruf am Buchungs-Tag); heute meist `nil`.
    private let rateProvider: ExchangeRateProviding?

    public init(repository: LedgerRepository, rules: RuleRepository, budgets: BudgetRepository,
                strategy: CategorizationStrategy = KeywordStrategy(),
                rateProvider: ExchangeRateProviding? = nil) {
        self.repository = repository
        self.ruleRepository = rules
        self.budgetRepository = budgets
        self.strategy = strategy
        self.rateProvider = rateProvider
    }

    // MARK: Kategorien

    public func categories(includeInactive: Bool = false) throws -> [BookingCategory] {
        try repository.categories(includeInactive: includeInactive)
    }

    /// Welche Arten je Kategorie tatsächlich wirksame Buchungen haben (Badges in der
    /// Kategorie-Liste); abgeleitet aus den Buchungen, nicht gespeichert.
    public func usedKindsByCategory() throws -> [Int64: Set<Kind>] {
        try repository.usedKindsByCategory()
    }

    /// Liefert die aktive Kategorie mit diesem Namen; legt sie an oder aktiviert sie wieder.
    /// Der Name ist global eindeutig (Groß-/Kleinschreibung egal).
    /// (Auch der Einstiegspunkt für spätere Importer.)
    public func ensureCategory(name: String) throws -> BookingCategory {
        let clean = try Self.cleanName(name)
        let all = try repository.categories(includeInactive: true)
        if let existing = all.first(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            if !existing.isActive { try repository.setCategoryActive(id: existing.id, isActive: true) }
            return BookingCategory(id: existing.id, name: existing.name, isActive: true)
        }
        return try repository.insertCategory(name: clean)
    }

    public func addCategory(name: String) throws -> BookingCategory {
        let clean = try Self.cleanName(name)
        let all = try repository.categories(includeInactive: false)
        if all.contains(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            throw LedgerError.invalid("Die Kategorie „\(clean)“ gibt es bereits.")
        }
        return try ensureCategory(name: clean)
    }

    public func renameCategory(id: Int64, name: String) throws {
        let clean = try Self.cleanName(name)
        let all = try repository.categories(includeInactive: true)
        guard all.contains(where: { $0.id == id }) else { throw LedgerError.invalid("Kategorie nicht gefunden.") }
        if all.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame }) {
            throw LedgerError.invalid("Die Kategorie „\(clean)“ gibt es bereits.")
        }
        try repository.renameCategory(id: id, name: clean)
    }

    /// Deaktiviert (oder aktiviert) eine Kategorie. Deaktivierte Kategorien kann man nicht
    /// mehr für neue Buchungen wählen, die Historie bleibt erhalten.
    public func setCategoryActive(id: Int64, isActive: Bool) throws {
        try repository.setCategoryActive(id: id, isActive: isActive)
    }

    /// Löscht eine Kategorie endgültig (inkl. ihrer Stichwort-Regeln).
    ///
    /// Mit `reassignTo` werden zuerst alle Buchungen (auch im Papierkorb) und Budgets auf die
    /// Zielkategorie umgehängt – Budgets gleicher Monate werden addiert, nichts geht verloren.
    /// Ohne Zielkategorie kann nur eine unverwendete Kategorie gelöscht werden; verwendete
    /// Kategorien lehnt die Datenbank mit „Kategorie wird noch verwendet“ ab.
    public func deleteCategory(id: Int64, reassignTo targetID: Int64? = nil) throws {
        let all = try repository.categories(includeInactive: true)
        guard all.contains(where: { $0.id == id }) else {
            throw LedgerError.invalid("Kategorie nicht gefunden.")
        }
        if let targetID {
            guard targetID != id else { throw LedgerError.invalid("Die Zielkategorie muss eine andere Kategorie sein.") }
            guard all.contains(where: { $0.id == targetID }) else {
                throw LedgerError.invalid("Zielkategorie nicht gefunden.")
            }
            try repository.reassignBookings(from: id, to: targetID)
            try budgetRepository.reassignBudgets(from: id, to: targetID)
        }
        try repository.deleteCategory(id: id)
    }

    private static func cleanName(_ name: String) throws -> String {
        let clean = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !clean.isEmpty else { throw LedgerError.invalid("Bitte einen Namen angeben.") }
        return clean
    }

    // MARK: Buchungen

    /// Buchungen eines Zeitraums; `kind` und `categoryID` sind optionale Filter.
    public func bookings(year: Int? = nil, month: Int? = nil, kind: Kind? = nil,
                         categoryID: Int64? = nil) throws -> [Booking] {
        try repository.bookings(in: try Self.range(year: year, month: month), kind: kind, categoryID: categoryID)
    }

    public func trashedBookings() throws -> [Booking] { try repository.trashedBookings() }

    /// Legt eine Buchung an (`draft.id == nil`) oder ändert sie. Gibt die ID zurück.
    @discardableResult
    public func save(_ draft: BookingDraft) throws -> Int64 {
        guard draft.amountCents > 0 else { throw LedgerError.invalid("Der Betrag muss größer als 0 sein.") }
        let all = try repository.categories(includeInactive: true)
        guard let category = all.first(where: { $0.id == draft.categoryID }) else {
            throw LedgerError.invalid("Die Kategorie existiert nicht.")
        }
        if !category.isActive {
            // Eine bestehende Buchung darf ihre (inzwischen deaktivierte) Kategorie behalten.
            var keepsCategory = false
            if let id = draft.id, let existing = try repository.booking(id: id) {
                keepsCategory = existing.categoryID == draft.categoryID
            }
            guard keepsCategory else { throw LedgerError.invalid("Die Kategorie ist deaktiviert.") }
        }
        var clean = draft
        clean.description = draft.description.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.person = draft.person.trimmingCharacters(in: .whitespacesAndNewlines)
        // Währung und Kurs: EUR rechnet nicht um; jede Fremdwährung braucht einen plausiblen Kurs.
        if clean.currency == .eur {
            clean.rate = .unit
        } else {
            guard let rate = clean.rate, ExchangeRate.isValidPPM(rate.ppm) else {
                throw LedgerError.invalid("Bitte einen Wechselkurs angeben (Euro je 1 \(clean.currency.code)).")
            }
            clean.rate = rate
        }
        if let id = clean.id {
            try repository.updateBooking(clean)
            return id
        }
        return try repository.insertBooking(clean)
    }

    /// Löschen = in den Papierkorb legen. Wiederherstellbar.
    public func moveToTrash(id: Int64) throws { try repository.moveToTrash(id: id) }
    public func restoreFromTrash(id: Int64) throws { try repository.restoreFromTrash(id: id) }

    /// Bereits verwendete Namen aus „Wer?“ – für Vorschläge im Buchungs-Dialog.
    public func knownPersons() throws -> [String] { try repository.knownPersons() }

    /// Kursvorschlag für den Buchungs-Dialog: erst die externe Quelle (heute meist keine,
    /// später z. B. der automatische Abruf am Buchungs-Tag), sonst der Kurs der letzten
    /// Buchung in dieser Währung.
    public func suggestedRate(for currency: Currency, date: CalendarDate) -> ExchangeRate? {
        if let provider = rateProvider, let provided = try? provider.rate(currency: currency, date: date) {
            return provided
        }
        return try? repository.lastUsedRate(for: currency)
    }

    // MARK: Statistik

    /// Jahre mit Buchungen, neueste zuerst; das aktuelle Jahr ist immer dabei.
    public func years() throws -> [Int] {
        Array(Set(try repository.years()).union([CalendarDate.today.year])).sorted(by: >)
    }

    /// Summen eines Zeitraums; `kind` und `categoryID` filtern dieselbe Menge wie
    /// `bookings(...)` – so folgen die Summen denselben Filtern wie die Liste.
    public func totals(year: Int? = nil, month: Int? = nil, kind: Kind? = nil,
                       categoryID: Int64? = nil) throws -> Totals {
        try repository.totals(in: try Self.range(year: year, month: month), kind: kind, categoryID: categoryID)
    }

    /// Jahresberichte für alle Jahre, ältestes zuerst (Grundlage des Mehrjahres-Diagramms).
    /// Die Kategorie-Auswahl eines Tabs wendet die Ansicht mit `applying(_:)` einzeln an.
    public func yearlyReports() throws -> [YearlyReport] {
        try years().sorted(by: <).map { try yearlyReport(year: $0) }
    }

    public func yearlyReport(year: Int) throws -> YearlyReport {
        let sums = try repository.monthlySums(year: year)
        var categoriesByID: [Int64: BookingCategory] = [:]
        for category in try repository.categories(includeInactive: true) { categoriesByID[category.id] = category }
        // Eine Zeile je Kategorie: Einnahmen und Ausgaben werden getrennt gesammelt
        // und die Monatsbeträge netto (Einnahmen − Ausgaben) gezeigt.
        var incomeByCategory: [Int64: [Int]] = [:]
        var expenseByCategory: [Int64: [Int]] = [:]
        for sum in sums where (1...12).contains(sum.month) {
            if sum.kind == .income {
                var months = incomeByCategory[sum.categoryID] ?? Array(repeating: 0, count: 12)
                months[sum.month - 1] = sum.cents
                incomeByCategory[sum.categoryID] = months
            } else {
                var months = expenseByCategory[sum.categoryID] ?? Array(repeating: 0, count: 12)
                months[sum.month - 1] = sum.cents
                expenseByCategory[sum.categoryID] = months
            }
        }
        var rows: [ReportRow] = []
        for id in Set(incomeByCategory.keys).union(expenseByCategory.keys) {
            guard let category = categoriesByID[id] else { continue }
            let income = incomeByCategory[id] ?? Array(repeating: 0, count: 12)
            let expense = expenseByCategory[id] ?? Array(repeating: 0, count: 12)
            rows.append(ReportRow(categoryID: id, name: category.name,
                                  months: zip(income, expense).map { $0 - $1 },
                                  incomeMonths: income, expenseMonths: expense))
        }
        rows.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return YearlyReport(year: year, rows: rows)
    }

    private static func range(year: Int?, month: Int?) throws -> DateRange? {
        guard let year else {
            if month != nil { throw LedgerError.invalid("Ein Monat braucht auch ein Jahr.") }
            return nil
        }
        guard let month else { return .year(year) }
        guard (1...12).contains(month) else { throw LedgerError.invalid("Ungültiger Monat.") }
        return .month(year, month)
    }

    // MARK: Automatische Kategorisierung

    public func rules() throws -> [KeywordRule] { try ruleRepository.rules() }

    public func addRule(keyword: String, categoryID: Int64) throws {
        let clean = keyword.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
        guard !clean.isEmpty else { throw LedgerError.invalid("Bitte ein Stichwort angeben.") }
        try ruleRepository.addRule(keyword: clean, categoryID: categoryID)
    }

    public func deleteRule(id: Int64) throws { try ruleRepository.deleteRule(id: id) }

    public func suggestCategory(description: String) throws -> Int64? {
        strategy.suggest(description: description, rules: try ruleRepository.rules())
    }
}
