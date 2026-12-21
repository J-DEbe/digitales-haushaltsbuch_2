import Foundation

/// Buchungsart. Die Rohwerte sind die Werte in der Datenbank-Spalte `type`.
public enum Kind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case income
    case expense

    public var id: String { rawValue }
    public var label: String { self == .income ? "Einnahme" : "Ausgabe" }
    public var pluralLabel: String { self == .income ? "Einnahmen" : "Ausgaben" }
}

/// Eine Kategorie ist art-neutral: Ob eine Buchung Einnahme oder Ausgabe ist,
/// entscheidet allein die Buchung (`Booking.kind`) – dieselbe Kategorie kann
/// beides enthalten. Der Name ist global eindeutig (Groß-/Kleinschreibung egal).
public struct BookingCategory: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var name: String
    public var isActive: Bool

    public init(id: Int64, name: String, isActive: Bool) {
        self.id = id
        self.name = name
        self.isActive = isActive
    }
}

/// Eine gespeicherte Buchung. `amountCents` ist immer positiv; die Richtung steckt in `kind`.
/// Der Betrag ist in `currency`; `rate` ist der gespeicherte Wechselkurs (Schnappschuss)
/// in Euro je 1 Einheit – für EUR immer `.unit`.
public struct Booking: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let date: CalendarDate
    public let amountCents: Int
    public let kind: Kind
    public let categoryID: Int64
    public let categoryName: String
    public let description: String
    /// Wer hat die Buchung getätigt (Name oder generische Angabe); leer, wenn nicht angegeben.
    public let person: String
    public let currency: Currency
    public let rate: ExchangeRate

    /// Der Betrag in Euro (über den gespeicherten Kurs, kaufmännisch gerundet).
    public var euroCents: Int { rate.euroCents(from: amountCents) }

    public init(id: Int64, date: CalendarDate, amountCents: Int, kind: Kind,
                categoryID: Int64, categoryName: String, description: String, person: String = "",
                currency: Currency = .eur, rate: ExchangeRate = .unit) {
        self.id = id
        self.date = date
        self.amountCents = amountCents
        self.kind = kind
        self.categoryID = categoryID
        self.categoryName = categoryName
        self.description = description
        self.person = person
        self.currency = currency
        self.rate = rate
    }
}

/// Eingabe zum Anlegen (`id == nil`) oder Ändern einer Buchung.
/// Bei Fremdwährung muss `rate` gesetzt sein (Euro braucht keinen Kurs); `LedgerService.save` prüft das.
public struct BookingDraft: Sendable {
    public var id: Int64?
    public var date: CalendarDate
    public var amountCents: Int
    public var kind: Kind
    public var categoryID: Int64
    public var description: String
    public var person: String
    public var currency: Currency
    public var rate: ExchangeRate?

    public init(id: Int64? = nil, date: CalendarDate, amountCents: Int, kind: Kind,
                categoryID: Int64, description: String = "", person: String = "",
                currency: Currency = .eur, rate: ExchangeRate? = nil) {
        self.id = id
        self.date = date
        self.amountCents = amountCents
        self.kind = kind
        self.categoryID = categoryID
        self.description = description
        self.person = person
        self.currency = currency
        self.rate = rate
    }
}

/// Stichwort-Regel für die automatische Kategorisierung.
/// Stichwort-Regel für die automatische Kategorisierung. Regeln sind art-neutral:
/// Ein Stichwort schlägt die Kategorie unabhängig von Einnahme/Ausgabe vor.
public struct KeywordRule: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let keyword: String
    public let categoryID: Int64
    public let categoryName: String
    public let categoryIsActive: Bool

    public init(id: Int64, keyword: String, categoryID: Int64, categoryName: String, categoryIsActive: Bool) {
        self.id = id
        self.keyword = keyword
        self.categoryID = categoryID
        self.categoryName = categoryName
        self.categoryIsActive = categoryIsActive
    }
}

public struct Totals: Equatable, Sendable {
    public var income: Int
    public var expense: Int
    public var balance: Int { income - expense }

    public init(income: Int = 0, expense: Int = 0) {
        self.income = income
        self.expense = expense
    }
}

/// Summe der *wirksamen* Beträge einer Kategorie in einem Monat (siehe Docs/DATABASE.md, View v_effective).
public struct MonthlySum: Hashable, Sendable {
    public let categoryID: Int64
    public let kind: Kind
    public let month: Int   // 1...12
    public let cents: Int

    public init(categoryID: Int64, kind: Kind, month: Int, cents: Int) {
        self.categoryID = categoryID
        self.kind = kind
        self.month = month
        self.cents = cents
    }
}

/// Eine Zeile des Jahresberichts: genau eine pro Kategorie. `months` ist der
/// Netto-Wert je Monat (`incomeMonths - expenseMonths`) – eine Kategorie kann
/// beides enthalten. Die getrennten Einnahmen-/Ausgaben-Monate bleiben erhalten,
/// damit Summenzeilen und Diagramme unverändert funktionieren.
public struct ReportRow: Identifiable, Hashable, Sendable {
    public var id: Int64 { categoryID }
    public let categoryID: Int64
    public let name: String
    public let months: [Int]        // Netto je Monat, genau 12 Werte
    public let incomeMonths: [Int]  // Einnahmen je Monat, genau 12 Werte
    public let expenseMonths: [Int] // Ausgaben je Monat, genau 12 Werte
    public var total: Int { months.reduce(0, +) }

    public init(categoryID: Int64, name: String, months: [Int],
                incomeMonths: [Int], expenseMonths: [Int]) {
        self.categoryID = categoryID
        self.name = name
        self.months = months
        self.incomeMonths = incomeMonths
        self.expenseMonths = expenseMonths
    }
}

public struct YearlyReport: Sendable {
    public let year: Int
    public let rows: [ReportRow]

    public init(year: Int, rows: [ReportRow]) {
        self.year = year
        self.rows = rows
    }

    private func sum(_ months: (ReportRow) -> [Int]) -> [Int] {
        var result = Array(repeating: 0, count: 12)
        for row in rows {
            for month in 0..<12 { result[month] += months(row)[month] }
        }
        return result
    }

    public var incomeByMonth: [Int] { sum(\.incomeMonths) }
    public var expenseByMonth: [Int] { sum(\.expenseMonths) }
    public var balanceByMonth: [Int] { zip(incomeByMonth, expenseByMonth).map { $0 - $1 } }
    public var totals: Totals { Totals(income: incomeByMonth.reduce(0, +), expense: expenseByMonth.reduce(0, +)) }
}
