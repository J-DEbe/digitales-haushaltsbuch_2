import Foundation

public enum BudgetStatus: Sendable {
    case ok        // unter 80 % verbraucht
    case warning   // 80 % bis 100 %
    case over      // überschritten
}

/// Ein Monat einer Kategorie – mit Übertrag aus den Vormonaten desselben Jahres.
public struct BudgetMonth: Equatable, Sendable {
    public let month: Int       // 1...12
    public let budget: Int      // geplant für diesen Monat
    public let carryIn: Int     // Übertrag aus dem Vormonat (kann negativ sein)
    public let spent: Int       // wirksame Ausgaben

    public var available: Int { budget + carryIn }
    public var remaining: Int { available - spent }

    public var status: BudgetStatus {
        if spent > available { return .over }
        if available > 0 && spent * 10 >= available * 8 { return .warning }   // ab 80 %, exakt in ganzen Cent
        return .ok
    }

    /// Anteil von `available`, der verbraucht ist (0...∞).
    public var fractionUsed: Double {
        if available > 0 { return Double(spent) / Double(available) }
        return spent > 0 ? 1 : 0
    }

    public init(month: Int, budget: Int, carryIn: Int, spent: Int) {
        self.month = month
        self.budget = budget
        self.carryIn = carryIn
        self.spent = spent
    }
}

public struct BudgetLine: Identifiable, Sendable {
    public var id: Int64 { category.id }
    public let category: BookingCategory
    public let months: [BudgetMonth]   // 12 Einträge

    public var yearBudget: Int { months.reduce(0) { $0 + $1.budget } }
    public var yearSpent: Int { months.reduce(0) { $0 + $1.spent } }
    public var hasBudget: Bool { yearBudget > 0 }

    public init(category: BookingCategory, months: [BudgetMonth]) {
        self.category = category
        self.months = months
    }
}

public struct BudgetPlan: Sendable {
    public let year: Int
    /// Kategorien, die für dieses Jahr ausdrücklich budgetiert wurden (es gibt Budgetzeilen dafür).
    public let lines: [BudgetLine]
    /// Kategorien mit Ausgaben, aber ohne Budgetzeilen in diesem Jahr – separat gemeldet,
    /// nicht in `lines` enthalten (die Ansicht entscheidet, ob und wie sie sie zeigt).
    public let unbudgeted: [BudgetLine]

    public init(year: Int, lines: [BudgetLine], unbudgeted: [BudgetLine] = []) {
        self.year = year
        self.lines = lines
        self.unbudgeted = unbudgeted
    }

    /// Summe über alle Kategorien für einen Monat (1...12).
    public func total(month: Int) -> BudgetMonth {
        let index = month - 1
        var budget = 0, carry = 0, spent = 0
        for line in lines where line.months.indices.contains(index) {
            budget += line.months[index].budget
            carry += line.months[index].carryIn
            spent += line.months[index].spent
        }
        return BudgetMonth(month: month, budget: budget, carryIn: carry, spent: spent)
    }

    public var yearBudget: Int { lines.reduce(0) { $0 + $1.yearBudget } }
    public var yearSpent: Int { lines.reduce(0) { $0 + $1.yearSpent } }
}

/// Jahresbudgets je Kategorie, aufgeteilt auf Monate, mit Übertrag innerhalb des Jahres.
///
/// Regel: Was in einem Monat übrig bleibt, steht im nächsten Monat zusätzlich zur Verfügung.
/// Am 1. Januar beginnt jede Kategorie wieder bei 0 – es gibt keinen Übertrag ins nächste Jahr.
/// `carryOverspend`: Überziehungen mindern die Folgemonate (Standard). Bei `false` wird nur Übriges übertragen.
public final class BudgetService {
    private let budgetRepository: BudgetRepository
    private let ledgerRepository: LedgerRepository
    private let carryOverspend: Bool

    /// Jahre, die die Datenbank für Budgets zulässt (CHECK in Migration 4).
    public static let minYear = 1900
    public static let maxYear = 9999

    /// Ob `year` als Budgetjahr gültig ist. Jedes Jahr in dieser Spanne ist planbar –
    /// auch Jahre ohne Buchungen oder Budgets (z. B. zum Nachtragen historischer Budgets).
    public static func isValidYear(_ year: Int) -> Bool { (minYear...maxYear).contains(year) }

    public init(budgets: BudgetRepository, ledger: LedgerRepository, carryOverspend: Bool = true) {
        self.budgetRepository = budgets
        self.ledgerRepository = ledger
        self.carryOverspend = carryOverspend
    }

    // MARK: Reine Rechenfunktionen (ohne Datenbank, leicht zu testen)

    /// Rechnet zwölf Monate mit Übertrag durch.
    public static func rollover(budget: [Int], spent: [Int], carryOverspend: Bool = true) -> [BudgetMonth] {
        var months: [BudgetMonth] = []
        var carry = 0
        for index in 0..<12 {
            let month = BudgetMonth(month: index + 1,
                                    budget: index < budget.count ? budget[index] : 0,
                                    carryIn: carry,
                                    spent: index < spent.count ? spent[index] : 0)
            months.append(month)
            carry = carryOverspend ? month.remaining : max(0, month.remaining)
        }
        return months
    }

    /// Verteilt einen Jahresbetrag gleichmäßig; übrige Cent landen im Dezember.
    public static func split(yearlyCents: Int) -> [Int] {
        let base = yearlyCents / 12
        var months = Array(repeating: base, count: 12)
        months[11] += yearlyCents - base * 12
        return months
    }

    // MARK: Lesen

    /// Der Plan für ein Jahr: nur Kategorien mit Budgetzeilen (ausdrücklich ausgewählt).
    /// Kategorien mit Ausgaben ohne Budget wandern nach `unbudgeted`.
    public func plan(year: Int) throws -> BudgetPlan {
        let categories = try ledgerRepository.categories(kind: .expense, includeInactive: true)
        var budgetByCategory: [Int64: [Int]] = [:]
        for entry in try budgetRepository.budgets(year: year) where (1...12).contains(entry.month) {
            var months = budgetByCategory[entry.categoryID] ?? Array(repeating: 0, count: 12)
            months[entry.month - 1] = entry.cents
            budgetByCategory[entry.categoryID] = months
        }
        var spentByCategory: [Int64: [Int]] = [:]
        for sum in try ledgerRepository.monthlySums(year: year) where sum.kind == .expense && (1...12).contains(sum.month) {
            var months = spentByCategory[sum.categoryID] ?? Array(repeating: 0, count: 12)
            months[sum.month - 1] = sum.cents
            spentByCategory[sum.categoryID] = months
        }
        var lines: [BudgetLine] = []
        var unbudgeted: [BudgetLine] = []
        for category in categories {
            let budget = budgetByCategory[category.id]
            let spent = spentByCategory[category.id]
            if let budget {
                lines.append(BudgetLine(category: category,
                                        months: Self.rollover(budget: budget, spent: spent ?? [], carryOverspend: carryOverspend)))
            } else if let spent {
                unbudgeted.append(BudgetLine(category: category,
                                             months: Self.rollover(budget: [], spent: spent, carryOverspend: carryOverspend)))
            }
        }
        func byName(_ a: BudgetLine, _ b: BudgetLine) -> Bool {
            a.category.name.localizedCaseInsensitiveCompare(b.category.name) == .orderedAscending
        }
        lines.sort(by: byName)
        unbudgeted.sort(by: byName)
        return BudgetPlan(year: year, lines: lines, unbudgeted: unbudgeted)
    }

    /// Jahre für die Jahresauswahl: Jahre mit Budgets, Jahre mit Buchungen (damit auch
    /// historische Budgets nachtragbar sind) und das aktuelle Jahr samt Nachbarn – neueste zuerst.
    public func budgetYears() throws -> [Int] {
        let current = CalendarDate.today.year
        var years = Set(try budgetRepository.years())
        years.formUnion(try ledgerRepository.years())
        years.formUnion([current - 1, current, current + 1])
        return Array(years).sorted(by: >)
    }

    /// Die 12 Monatsbudgets einer Kategorie (für den Editor).
    public func monthlyBudget(categoryID: Int64, year: Int) throws -> [Int] {
        var months = Array(repeating: 0, count: 12)
        for entry in try budgetRepository.budgets(year: year) where entry.categoryID == categoryID && (1...12).contains(entry.month) {
            months[entry.month - 1] = entry.cents
        }
        return months
    }

    // MARK: Schreiben

    public func setBudget(categoryID: Int64, year: Int, monthlyCents: [Int]) throws {
        guard Self.isValidYear(year) else { throw LedgerError.invalid("Das Jahr muss zwischen \(Self.minYear) und \(Self.maxYear) liegen.") }
        guard monthlyCents.count == 12 else { throw LedgerError.invalid("Ein Budget braucht genau 12 Monatswerte.") }
        guard monthlyCents.allSatisfy({ $0 >= 0 }) else { throw LedgerError.invalid("Budgets dürfen nicht negativ sein.") }
        let categories = try ledgerRepository.categories(kind: .expense, includeInactive: true)
        guard categories.contains(where: { $0.id == categoryID }) else {
            throw LedgerError.invalid("Budgets gibt es nur für Ausgaben-Kategorien.")
        }
        try budgetRepository.saveBudgets(year: year, monthlyCentsByCategory: [categoryID: monthlyCents])
    }

    /// Legt den genannten Kategorien das Budget für `year` an. Die Monatsbeträge werden aus den
    /// Zeilen von `seedFromYear` (meist das Vorjahr) je Monat übernommen, sonst sind es 0.
    /// Kategorien, die für `year` schon Zeilen haben, werden übersprungen.
    /// Gibt die Zahl der wirklich angelegten Kategorien zurück.
    @discardableResult
    public func addBudgets(categoryIDs: [Int64], year: Int, seedFromYear: Int? = nil) throws -> Int {
        guard Self.isValidYear(year) else { throw LedgerError.invalid("Das Jahr muss zwischen \(Self.minYear) und \(Self.maxYear) liegen.") }
        let categories = try ledgerRepository.categories(kind: .expense, includeInactive: true)
        for id in categoryIDs where !categories.contains(where: { $0.id == id }) {
            throw LedgerError.invalid("Budgets gibt es nur für Ausgaben-Kategorien.")
        }
        var seed: [Int64: [Int]] = [:]
        if let seedFromYear {
            for entry in try budgetRepository.budgets(year: seedFromYear) where (1...12).contains(entry.month) {
                var months = seed[entry.categoryID] ?? Array(repeating: 0, count: 12)
                months[entry.month - 1] = entry.cents
                seed[entry.categoryID] = months
            }
        }
        var alreadyBudgeted = Set<Int64>()
        for entry in try budgetRepository.budgets(year: year) { alreadyBudgeted.insert(entry.categoryID) }
        var toAdd: [Int64: [Int]] = [:]
        for id in categoryIDs where !alreadyBudgeted.contains(id) {
            toAdd[id] = seed[id] ?? Array(repeating: 0, count: 12)
        }
        guard !toAdd.isEmpty else { return 0 }
        try budgetRepository.saveBudgets(year: year, monthlyCentsByCategory: toAdd)
        return toAdd.count
    }

    /// Entfernt das Budget einer Kategorie für ein Jahr (andere Jahre bleiben unberührt).
    public func removeBudget(categoryID: Int64, year: Int) throws {
        let categories = try ledgerRepository.categories(kind: .expense, includeInactive: true)
        guard categories.contains(where: { $0.id == categoryID }) else {
            throw LedgerError.invalid("Budgets gibt es nur für Ausgaben-Kategorien.")
        }
        try budgetRepository.deleteBudgets(categoryID: categoryID, year: year)
    }

    /// Kopiert alle Budgets von `source` nach `target` (vorhandene Werte dieser Kategorien werden ersetzt).
    /// Gibt die Zahl der kopierten Kategorien zurück.
    @discardableResult
    public func copyBudgets(from source: Int, to target: Int) throws -> Int {
        guard Self.isValidYear(target) else { throw LedgerError.invalid("Das Jahr muss zwischen \(Self.minYear) und \(Self.maxYear) liegen.") }
        var byCategory: [Int64: [Int]] = [:]
        for entry in try budgetRepository.budgets(year: source) where (1...12).contains(entry.month) {
            var months = byCategory[entry.categoryID] ?? Array(repeating: 0, count: 12)
            months[entry.month - 1] = entry.cents
            byCategory[entry.categoryID] = months
        }
        guard !byCategory.isEmpty else { throw LedgerError.invalid("Für \(source) sind keine Budgets vorhanden.") }
        try budgetRepository.saveBudgets(year: target, monthlyCentsByCategory: byCategory)
        return byCategory.count
    }
}
