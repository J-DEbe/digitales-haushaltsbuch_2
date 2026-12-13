import Foundation

public enum GermanMonths {
    public static let names = ["Januar", "Februar", "März", "April", "Mai", "Juni",
                               "Juli", "August", "September", "Oktober", "November", "Dezember"]
    public static let short = ["Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov", "Dez"]
}

/// Ein Kalendertag ohne Uhrzeit und Zeitzone (Jahr, Monat, Tag).
/// Bewusst kein `Date`: Buchungen sollen nie wegen einer Zeitzone auf einen anderen Tag rutschen.
/// In der Datenbank steht der Tag als Text `YYYY-MM-DD`.
public struct CalendarDate: Hashable, Comparable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    /// nil, wenn der Tag nicht existiert (z. B. 30.02.).
    public init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month),
              day >= 1, day <= CalendarDate.daysIn(year: year, month: month) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// Liest `YYYY-MM-DD`.
    public init?(iso: String) {
        guard iso.allSatisfy({ $0 == "-" || ($0 >= "0" && $0 <= "9") }) else { return nil }
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    /// Der Kalendertag, an dem `date` in `calendar` (Standard: aktuelle Zeitzone) liegt.
    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.year = c.year ?? 1970
        self.month = c.month ?? 1
        self.day = c.day ?? 1
    }

    init(uncheckedYear year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public static var today: CalendarDate { CalendarDate(Date()) }

    /// "2026-12-11"
    public var iso: String { String(format: "%04d-%02d-%02d", year, month, day) }
    /// "11.12.2026"
    public var germanString: String { String(format: "%02d.%02d.%04d", day, month, year) }
    /// Mittags in der aktuellen Zeitzone – für SwiftUI-DatePicker.
    public var date: Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    public static func < (lhs: CalendarDate, rhs: CalendarDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    static func daysIn(year: Int, month: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

/// Halboffener Zeitraum [start, end). So bleiben Monats- und Jahresgrenzen immer exakt.
public struct DateRange: Hashable, Sendable {
    public let start: CalendarDate
    public let end: CalendarDate   // exklusiv

    public init(start: CalendarDate, end: CalendarDate) {
        self.start = start
        self.end = end
    }

    public static func year(_ year: Int) -> DateRange {
        let y = min(max(year, 1), 9998)
        return DateRange(start: CalendarDate(uncheckedYear: y, month: 1, day: 1),
                         end: CalendarDate(uncheckedYear: y + 1, month: 1, day: 1))
    }

    public static func month(_ year: Int, _ month: Int) -> DateRange {
        let y = min(max(year, 1), 9998)
        let m = min(max(month, 1), 12)
        let end = (m == 12) ? CalendarDate(uncheckedYear: y + 1, month: 1, day: 1)
                            : CalendarDate(uncheckedYear: y, month: m + 1, day: 1)
        return DateRange(start: CalendarDate(uncheckedYear: y, month: m, day: 1), end: end)
    }

    /// Alles, was die Datenbank je enthalten kann.
    public static let all = DateRange(start: CalendarDate(uncheckedYear: 1, month: 1, day: 1),
                                      end: CalendarDate(uncheckedYear: 9999, month: 12, day: 31))
}
