import Foundation

/// Schnittstellen zur Datenhaltung. HBCore definiert sie, HBStore implementiert sie.
/// Repositories enthalten keine Fachregeln – die stehen in den Services.

public protocol LedgerRepository {
    // Kategorien
    func categories(includeInactive: Bool) throws -> [BookingCategory]
    func insertCategory(name: String) throws -> BookingCategory
    /// Welche Arten (Einnahme/Ausgabe) je Kategorie tatsächlich wirksame Buchungen
    /// haben – abgeleitet aus den Buchungen, nie gespeichert. Fehlt eine ID, hat die
    /// Kategorie keine wirksamen Buchungen.
    func usedKindsByCategory() throws -> [Int64: Set<Kind>]
    func renameCategory(id: Int64, name: String) throws
    func setCategoryActive(id: Int64, isActive: Bool) throws
    /// Löscht eine Kategorie endgültig. Die Datenbank schützt selbst: Sie lehnt ab,
    /// solange Buchungen oder Budgets darauf verweisen (Trigger „Kategorie wird noch verwendet“).
    func deleteCategory(id: Int64) throws
    /// Buchungen (auch im Papierkorb) von der einen auf die andere Kategorie umhängen.
    func reassignBookings(from sourceID: Int64, to targetID: Int64) throws

    // Buchungen (alles außer `trashedBookings` ignoriert Gelöschtes)
    /// `kind` und `categoryID` sind optionale Filter (`nil` = keiner).
    func bookings(in range: DateRange?, kind: Kind?, categoryID: Int64?) throws -> [Booking]
    func trashedBookings() throws -> [Booking]
    func booking(id: Int64) throws -> Booking?
    func insertBooking(_ draft: BookingDraft) throws -> Int64
    func updateBooking(_ draft: BookingDraft) throws
    func moveToTrash(id: Int64) throws
    func restoreFromTrash(id: Int64) throws

    // Statistik – liest die *wirksamen* Beträge
    func years() throws -> [Int]
    /// Summen eines Zeitraums; `kind` und `categoryID` filtern (wie bei `bookings`).
    func totals(in range: DateRange?, kind: Kind?, categoryID: Int64?) throws -> Totals
    func monthlySums(year: Int) throws -> [MonthlySum]

    /// Bereits verwendete Personen („Wer?“-Vorschläge), am häufigsten zuerst.
    func knownPersons() throws -> [String]

    /// Kurs der letzten Buchung in dieser Währung (Vorschlag im Buchungs-Dialog);
    /// `nil`, wenn die Währung noch nie verwendet wurde.
    func lastUsedRate(for currency: Currency) throws -> ExchangeRate?
}

public protocol RuleRepository {
    func rules() throws -> [KeywordRule]
    func addRule(keyword: String, categoryID: Int64) throws
    func deleteRule(id: Int64) throws
}

public struct BudgetEntry: Hashable, Sendable {
    public let categoryID: Int64
    public let month: Int
    public let cents: Int

    public init(categoryID: Int64, month: Int, cents: Int) {
        self.categoryID = categoryID
        self.month = month
        self.cents = cents
    }
}

/// Gespeicherte Übertrags-Regeln eines Budgets (Kategorie + Jahr).
public struct BudgetPolicyEntry: Hashable, Sendable {
    public let categoryID: Int64
    public let year: Int
    public let policy: BudgetPolicy

    public init(categoryID: Int64, year: Int, policy: BudgetPolicy) {
        self.categoryID = categoryID
        self.year = year
        self.policy = policy
    }
}

public protocol BudgetRepository {
    func budgets(year: Int) throws -> [BudgetEntry]
    /// Ersetzt die 12 Monatsbudgets jeder genannten Kategorie – alles in einer Transaktion.
    func saveBudgets(year: Int, monthlyCentsByCategory: [Int64: [Int]]) throws
    /// Budgets einer Kategorie auf eine andere umhängen: gleiche Monate werden addiert
    /// (nichts geht verloren), danach gehört die Quelle keine Budgets mehr. Die
    /// Übertrags-Regeln wandern mit, sofern die Ziel-Kategorie keine eigenen hat.
    func reassignBudgets(from sourceID: Int64, to targetID: Int64) throws
    /// Jahre, für die überhaupt Budgetzeilen existieren, neueste zuerst.
    /// Eine Kategorie gilt als budgetiert für ein Jahr, genau wenn für sie Zeilen existieren.
    func years() throws -> [Int]
    /// Entfernt alle Monatsbudgets einer Kategorie in einem Jahr. Andere Jahre bleiben unberührt.
    func deleteBudgets(categoryID: Int64, year: Int) throws

    // Übertrags-Regeln je Budget (fehlende Einträge = Standard-Regeln, siehe `BudgetPolicy`)
    /// Explizit gespeicherte Regeln für alle Budgets eines Jahres.
    func policies(year: Int) throws -> [BudgetPolicyEntry]
    /// Legt oder ersetzt die Regeln eines Budgets an.
    func savePolicy(categoryID: Int64, year: Int, policy: BudgetPolicy) throws
    /// Entfernt die Regeln eines Budgets; andere Jahre bleiben unberührt.
    func deletePolicy(categoryID: Int64, year: Int) throws
}
