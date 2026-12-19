import Foundation

public enum BudgetStatus: Sendable {
    case ok        // unter 80 % verbraucht
    case warning   // 80 % bis 100 %
    case over      // überschritten
}

/// Wie ein Budget seine Monate verbindet – je Budget (Kategorie + Jahr) frei wählbar.
/// Alle drei Regeln sind unabhängig; Standard ist durchgängig „an“ (das Verhalten von heute).
public struct BudgetPolicy: Equatable, Hashable, Sendable {
    /// Übriges Budget wandert in den nächsten Monat (sonst bleibt es liegen und wird nicht übertragen).
    public var carryUnused: Bool
    /// Überziehungen mindern die Folgemonate (sonst steht jeder Monat für sich).
    public var carryOverspend: Bool
    /// Ein Speichern einer Buchung, die den Monat überzieht, öffnet das Fenster
    /// „Wie soll mit dem Überzug umgegangen werden?“ (abschaltbar je Budget).
    public var warnOnOverspend: Bool

    public init(carryUnused: Bool = true, carryOverspend: Bool = true, warnOnOverspend: Bool = true) {
        self.carryUnused = carryUnused
        self.carryOverspend = carryOverspend
        self.warnOnOverspend = warnOnOverspend
    }

    /// Regeln ohne eigenen Eintrag: alles an (Standard für bestehende Budgets).
    public static let standard = BudgetPolicy()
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

/// Wie viel von einem Jahresbudget ist verbraucht – und wie viel sollte es bis hierhin sein?
/// Reine abgeleitete Werte (keine Speicherung): `usedFraction` = ausgegeben ÷ Jahresbudget
/// (kann über 1 liegen), `targetFraction` = planmäßiger Anteil bis jetzt – die vollen
/// Monatsbeträge aller abgeschlossenen Monate plus `dayFraction` des Monatsbetrags im
/// `targetMonth`-Monat, geteilt durch das Jahresbudget. Das Soll folgt damit der monatlichen
/// Verteilung und ist tagesgenau: Am 18.12. soll der Anteil von 18/31 Dezember erreicht sein.
public struct BudgetProgress: Equatable, Sendable {
    public let usedFraction: Double
    public let targetFraction: Double

    /// Ob schon über der Soll-Linie verbraucht (die Ansicht färbt dann rot).
    public var overTarget: Bool { usedFraction > targetFraction }

    /// `nil`, wenn kein Jahresbudget geplant ist (nichts, woran man messen könnte).
    /// `dayFraction` (0 … 1, standardmäßig 1) ist der bis heute vergangene Anteil des
    /// `targetMonth`-Monats; abgeschlossene Monate davor zählen vollständig.
    public init?(spentCents: Int, monthlyBudgets: [Int], targetMonth: Int, dayFraction: Double = 1) {
        let yearBudget = monthlyBudgets.reduce(0, +)
        guard yearBudget > 0 else { return nil }
        let month = max(0, min(targetMonth, 12))
        let complete = monthlyBudgets.prefix(max(0, month - 1)).reduce(0, +)
        let current = month > 0 ? Double(monthlyBudgets[month - 1]) * min(max(dayFraction, 0), 1) : 0
        usedFraction = Double(spentCents) / Double(yearBudget)
        targetFraction = (Double(complete) + current) / Double(yearBudget)
    }

    /// Fortschritt einer Budget-Zeile.
    public static func line(_ line: BudgetLine, targetMonth: Int, dayFraction: Double = 1) -> BudgetProgress? {
        BudgetProgress(spentCents: line.yearSpent, monthlyBudgets: line.months.map(\.budget),
                       targetMonth: targetMonth, dayFraction: dayFraction)
    }
}

/// Jahresbudgets je Kategorie, aufgeteilt auf Monate, mit Übertrag innerhalb des Jahres.
///
/// Regel: Was in einem Monat übrig bleibt oder fehlt, kann in den Folgemonat übergehen –
/// oder auch nicht; das entscheidet die `BudgetPolicy` jedes Budgets (siehe `BudgetService.init`
/// für den Standard von Budgets ohne eigenen Eintrag). Am 1. Januar beginnt jede Kategorie
/// wieder bei 0 – es gibt keinen Übertrag ins nächste Jahr.
public final class BudgetService {
    private let budgetRepository: BudgetRepository
    private let ledgerRepository: LedgerRepository
    /// Regeln für Budgets, die keine eigenen haben.
    private let defaultPolicy: BudgetPolicy

    /// Jahre, die die Datenbank für Budgets zulässt (CHECK in Migration 4).
    public static let minYear = 1900
    public static let maxYear = 9999

    /// Ob `year` als Budgetjahr gültig ist. Jedes Jahr in dieser Spanne ist planbar –
    /// auch Jahre ohne Buchungen oder Budgets (z. B. zum Nachtragen historischer Budgets).
    public static func isValidYear(_ year: Int) -> Bool { (minYear...maxYear).contains(year) }

    /// Wie weit ist das Jahr `year` heute? Vergangenes Jahr: fertig (Monat 12, voller Anteil).
    /// Laufendes Jahr: der aktuelle Monat plus sein bis heute vergangener Tagesanteil
    /// (Tag ÷ Tage im Monat – tagesgenau, z. B. am 18.12. ist 18/31 des Dezember vergangen).
    /// Zukunft: `nil` (nichts vergangen). Kalendersjahr, passend zu den Monatsbudgets.
    public static func elapsed(year: Int, today: CalendarDate) -> (month: Int, dayFraction: Double)? {
        if year < today.year { return (12, 1) }
        if year == today.year { return (today.month, Double(today.day) / Double(CalendarDate.daysIn(year: today.year, month: today.month))) }
        return nil
    }

    /// Bis zu welchem Monat (und Tagesanteil) ist das Jahr `year` heute vergangen
    /// (s. `elapsed`); `nil` in der Zukunft.
    public static func targetMonth(year: Int, today: CalendarDate) -> Int? {
        elapsed(year: year, today: today)?.month
    }

    public init(budgets: BudgetRepository, ledger: LedgerRepository, defaultPolicy: BudgetPolicy = .standard) {
        self.budgetRepository = budgets
        self.ledgerRepository = ledger
        self.defaultPolicy = defaultPolicy
    }

    // MARK: Reine Rechenfunktionen (ohne Datenbank, leicht zu testen)

    /// Rechnet zwölf Monate mit Übertrag durch; was über- oder untergeht, folgt der `policy`.
    public static func rollover(budget: [Int], spent: [Int], policy: BudgetPolicy = .standard) -> [BudgetMonth] {
        var months: [BudgetMonth] = []
        var carry = 0
        for index in 0..<12 {
            let month = BudgetMonth(month: index + 1,
                                    budget: index < budget.count ? budget[index] : 0,
                                    carryIn: carry,
                                    spent: index < spent.count ? spent[index] : 0)
            months.append(month)
            if month.remaining >= 0 {
                carry = policy.carryUnused ? month.remaining : 0
            } else {
                carry = policy.carryOverspend ? month.remaining : 0
            }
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

    /// Verteilt `delta` gleichmäßig auf die Monatsbeträge (negativ = kürzen); beim Zuschlag
    /// landet der Cent-Rest im letzten Monat, beim Kürzen in den ersten Monaten. Ergebnisse
    /// werden nie unter 0; ein negatives `delta`, das nicht vollständig verteilt werden kann,
    /// kürzt so weit wie möglich (der Aufrufer erkennt den Rest an der Summe).
    public static func adjust(months: [Int], by delta: Int) -> [Int] {
        guard !months.isEmpty else { return [] }
        var result = months
        if delta >= 0 {
            let base = delta / months.count
            result = months.map { $0 + base }
            result[months.count - 1] += delta - base * months.count
            return result
        }
        var toRemove = -delta
        var active = Array(0..<months.count).filter { months[$0] > 0 }
        while toRemove > 0 && !active.isEmpty {
            let share = max(1, toRemove / active.count)
            for index in active {
                let cut = min(result[index], share, toRemove)
                result[index] -= cut
                toRemove -= cut
                if toRemove == 0 { break }
            }
            active = active.filter { result[$0] > 0 }
        }
        return result
    }

    // MARK: Lesen

    /// Der Plan für ein Jahr: nur Kategorien mit Budgetzeilen (ausdrücklich ausgewählt).
    /// Kategorien mit Ausgaben ohne Budget wandern nach `unbudgeted`.
    /// Jedes Budget überträgt nach seinen eigenen Regeln (`policy(categoryID:year:)`),
    /// Kategorien ohne eigenen Eintrag nach `defaultPolicy`.
    public func plan(year: Int) throws -> BudgetPlan {
        let categories = try ledgerRepository.categories(kind: .expense, includeInactive: true)
        var budgetByCategory: [Int64: [Int]] = [:]
        for entry in try budgetRepository.budgets(year: year) where (1...12).contains(entry.month) {
            var months = budgetByCategory[entry.categoryID] ?? Array(repeating: 0, count: 12)
            months[entry.month - 1] = entry.cents
            budgetByCategory[entry.categoryID] = months
        }
        var policyByCategory: [Int64: BudgetPolicy] = [:]
        for entry in try budgetRepository.policies(year: year) { policyByCategory[entry.categoryID] = entry.policy }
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
                                        months: Self.rollover(budget: budget, spent: spent ?? [],
                                                              policy: policyByCategory[category.id] ?? defaultPolicy)))
            } else if let spent {
                unbudgeted.append(BudgetLine(category: category,
                                             months: Self.rollover(budget: [], spent: spent, policy: defaultPolicy)))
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

    private func validate(categoryID: Int64, year: Int) throws {
        guard Self.isValidYear(year) else { throw LedgerError.invalid("Das Jahr muss zwischen \(Self.minYear) und \(Self.maxYear) liegen.") }
        let categories = try ledgerRepository.categories(kind: .expense, includeInactive: true)
        guard categories.contains(where: { $0.id == categoryID }) else {
            throw LedgerError.invalid("Budgets gibt es nur für Ausgaben-Kategorien.")
        }
    }

    public func setBudget(categoryID: Int64, year: Int, monthlyCents: [Int]) throws {
        try validate(categoryID: categoryID, year: year)
        guard monthlyCents.count == 12 else { throw LedgerError.invalid("Ein Budget braucht genau 12 Monatswerte.") }
        guard monthlyCents.allSatisfy({ $0 >= 0 }) else { throw LedgerError.invalid("Budgets dürfen nicht negativ sein.") }
        try budgetRepository.saveBudgets(year: year, monthlyCentsByCategory: [categoryID: monthlyCents])
    }

    /// Legt den genannten Kategorien das Budget für `year` an. Die Monatsbeträge werden aus den
    /// Zeilen von `seedFromYear` (meist das Vorjahr) je Monat übernommen, sonst sind es 0.
    /// `policy` setzt die Übertrags-Regeln aller neuen Budgets (ohne Merge mit dem Seed-Jahr).
    /// Kategorien, die für `year` schon Zeilen haben, werden übersprungen.
    /// Gibt die Zahl der wirklich angelegten Kategorien zurück.
    @discardableResult
    public func addBudgets(categoryIDs: [Int64], year: Int, seedFromYear: Int? = nil, policy: BudgetPolicy? = nil) throws -> Int {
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
        if let policy {
            for id in toAdd.keys { try budgetRepository.savePolicy(categoryID: id, year: year, policy: policy) }
        }
        return toAdd.count
    }

    /// Entfernt das Budget einer Kategorie für ein Jahr (andere Jahre bleiben unberührt),
    /// inkl. ihrer Übertrags-Regeln.
    public func removeBudget(categoryID: Int64, year: Int) throws {
        try validate(categoryID: categoryID, year: year)
        try budgetRepository.deleteBudgets(categoryID: categoryID, year: year)
        try budgetRepository.deletePolicy(categoryID: categoryID, year: year)
    }

    /// Kopiert alle Budgets von `source` nach `target` (vorhandene Werte dieser Kategorien werden ersetzt).
    /// Die Übertrags-Regeln wandern mit: kopierte Kategorien übernehmen die Regeln des Quelljahres
    /// (ohne eigene Zeile dort den Standard) – alte Ziel-Regeln derselben Kategorie entfallen.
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
        var policiesByCategory: [Int64: BudgetPolicy] = [:]
        for entry in try budgetRepository.policies(year: source) where byCategory[entry.categoryID] != nil {
            policiesByCategory[entry.categoryID] = entry.policy
        }
        for categoryID in byCategory.keys {
            try budgetRepository.deletePolicy(categoryID: categoryID, year: target)
            if let policy = policiesByCategory[categoryID] {
                try budgetRepository.savePolicy(categoryID: categoryID, year: target, policy: policy)
            }
        }
        return byCategory.count
    }

    // MARK: Übertrags-Regeln je Budget

    /// Die Regeln eines Budgets; ohne eigenen Eintrag gilt `defaultPolicy`.
    public func policy(categoryID: Int64, year: Int) throws -> BudgetPolicy {
        try budgetRepository.policies(year: year).first(where: { $0.categoryID == categoryID })?.policy ?? defaultPolicy
    }

    /// Setzt die Übertrags-Regeln eines Budgets (das Budget selbst bleibt unberührt).
    public func setPolicy(categoryID: Int64, year: Int, policy: BudgetPolicy) throws {
        try validate(categoryID: categoryID, year: year)
        try budgetRepository.savePolicy(categoryID: categoryID, year: year, policy: policy)
    }

    // MARK: Überzüge auffangen

    /// Der überzogene Monat dieser Kategorie (Ausgaben > Verfügbares) – unabhängig von der
    /// Warneinstellung; `nil`, wenn die Kategorie in diesem Monat nicht überzogen ist
    /// (oder gar kein Budget hat).
    public func overspentMonth(categoryID: Int64, year: Int, month: Int) throws -> BudgetMonth? {
        guard (1...12).contains(month) else { return nil }
        let plan = try plan(year: year)
        guard let line = plan.lines.first(where: { $0.category.id == categoryID }) else { return nil }
        let data = line.months[month - 1]
        return data.status == .over ? data : nil
    }

    /// Wie `overspentMonth`, aber nur wenn die Regeln des Budgets warnen wollen
    /// (`BudgetPolicy.warnOnOverspend`) – der Einstiegspunkt nach dem Speichern einer Buchung.
    public func overspendWarning(categoryID: Int64, year: Int, month: Int) throws -> BudgetLine? {
        guard try overspentMonth(categoryID: categoryID, year: year, month: month) != nil,
              try policy(categoryID: categoryID, year: year).warnOnOverspend else { return nil }
        return try plan(year: year).lines.first(where: { $0.category.id == categoryID })
    }

    /// Die gewählte Reaktion auf einen Überzug. Angepasst werden nur die Monatsbeträge
    /// NACH dem überzogenen Monat (manuelles Anpassen nutzt den bestehenden Budget-Editor).
    public enum OverspendAction: Sendable {
        /// Den Überzug gleichmäßig auf die Folgemonate verteilen (deren Budgets werden gekürzt).
        case spreadOverrun
        /// Das Jahresbudget um `cents` erhöhen: die Folgemonate bekommen den Betrag gleichmäßig dazu.
        case increaseYearly(cents: Int)
    }

    /// Wendet eine Überzugs-Aktion auf ein Budget an. `.spreadOverrun` scheitert mit einer
    /// Meldung, wenn der Überzug die Folgemonate nicht vollständig verteilen lässt
    /// (die dann zu klein sind – das Jahresbudget müsste stattdessen erhöht werden).
    public func applyOverspend(categoryID: Int64, year: Int, month: Int, action: OverspendAction) throws {
        try validate(categoryID: categoryID, year: year)
        guard (1...12).contains(month) else { throw LedgerError.invalid("Ungültiger Monat.") }
        switch action {
        case .spreadOverrun:
            guard let over = try overspentMonth(categoryID: categoryID, year: year, month: month) else {
                throw LedgerError.invalid("Dieser Monat ist nicht überzogen.")
            }
            try adjustFollowMonths(categoryID: categoryID, year: year, month: month,
                                   delta: -(over.spent - over.available), requireExact: true)
        case .increaseYearly(let cents):
            guard cents > 0 else { throw LedgerError.invalid("Bitte einen Betrag über 0 angeben.") }
            try adjustFollowMonths(categoryID: categoryID, year: year, month: month, delta: cents, requireExact: false)
        }
    }

    private func adjustFollowMonths(categoryID: Int64, year: Int, month: Int, delta: Int, requireExact: Bool) throws {
        var months = try monthlyBudget(categoryID: categoryID, year: year)
        let follow = Array(months[month...])
        let adjusted = Self.adjust(months: follow, by: delta)
        if requireExact && adjusted.reduce(0, +) != follow.reduce(0, +) + delta {
            throw LedgerError.invalid("Der Überzug lässt sich nicht vollständig auf die Folgemonate verteilen – "
                + "sie sind schon zu klein. Erhöhen Sie stattdessen das Jahresbudget oder passen Sie die Monate manuell an.")
        }
        months.replaceSubrange(month..., with: adjusted)
        try setBudget(categoryID: categoryID, year: year, monthlyCents: months)
    }
}
