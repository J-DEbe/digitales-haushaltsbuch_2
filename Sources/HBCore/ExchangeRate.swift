import Foundation

/// Wechselkurs: wie viel Euro entspricht 1 Einheit der Fremdwährung?
/// Gespeichert als ganze Zahl „ppm“ (parts per million): Euro je 1 Einheit × 1 000 000.
/// Beispiel: 1 USD = 0,923456 € → `ppm = 923_456`. Für EUR immer `1_000_000` (`.unit`).
/// Wie überall ist Geld eine ganze Zahl – hier die Komponente, mit der Fremdwährungs-Cent
/// in Euro-Cent werden.
public struct ExchangeRate: Hashable, Sendable, Codable {
    /// Euro je 1 Einheit der Fremdwährung × 1 000 000.
    public let ppm: Int

    /// Einheitskurs (EUR): rechnet nichts um.
    public static let unit = ExchangeRate(ppm: 1_000_000)

    /// Plausibilitätsgrenzen; dieselben stehen als CHECK-Regel in Migration 6.
    public static let minimumPPM = 1
    public static let maximumPPM = 100_000_000

    public init(ppm: Int) {
        self.ppm = ppm
    }

    public static func isValidPPM(_ ppm: Int) -> Bool {
        minimumPPM <= ppm && ppm <= maximumPPM
    }

    /// Cent in der Fremdwährung → Cent in Euro, kaufmännisch gerundet.
    /// Dieselbe Rechnung steht in der Datenbank in der View `v_effective` (Docs/DATABASE.md).
    public func euroCents(from foreignCents: Int) -> Int {
        let product = foreignCents * ppm
        let half = 500_000
        return product >= 0 ? (product + half) / 1_000_000 : -((-product + half) / 1_000_000)
    }

    /// Liest „0,9234“, „0.923456“, „1,5“ als ppm (deutsche und englische Schreibweise,
    /// wie `Money.parse`; mehr als 6 Nachkommastellen werden kaufmännisch gerundet).
    public static func parse(_ text: String) throws -> ExchangeRate {
        let invalid = LedgerError.invalid("„\(text.trimmingCharacters(in: .whitespacesAndNewlines))“ ist kein gültiger Wechselkurs (z. B. 0,9234 € je 1 USD).")
        var s = text.replacingOccurrences(of: "€", with: "")
        s.removeAll(where: { $0.isWhitespace })
        guard !s.isEmpty else { throw LedgerError.invalid("Bitte einen Wechselkurs angeben.") }
        if s.hasPrefix("+") { s.removeFirst() }
        guard !s.hasPrefix("-") else { throw invalid }   // Kurse sind positiv

        if let comma = s.lastIndex(of: ","), let dot = s.lastIndex(of: ".") {
            if comma > dot {   // 1.234,56 → Punkt ist Tausendertrenner, Komma das Dezimalkomma
                s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {           // 1,234.56
                s = s.replacingOccurrences(of: ",", with: "")
            }
        } else if s.contains(",") {
            s = s.replacingOccurrences(of: ",", with: ".")
        }
        // Ein einzelner Punkt ist beim Kurs immer das Dezimalkomma („1.234“ = 1,234), nie Tausendertrenner.

        let parts = s.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, parts[0].allSatisfy(isDigit), parts[0].count <= 9,
              let whole = Int(parts[0]) else { throw invalid }

        var fraction = Array(parts.count == 2 ? parts[1] : "")
        guard fraction.allSatisfy(isDigit) else { throw invalid }
        var scaled = 0
        var wholePart = whole
        if fraction.count >= 6 {
            scaled = Int(String(fraction.prefix(6))) ?? 0
            if fraction.count > 6, let next = Int(String(fraction[6])), next >= 5 {
                scaled += 1                                        // kaufmännisch runden
                if scaled >= 1_000_000 { scaled -= 1_000_000; wholePart += 1 }
            }
        } else {
            fraction.append(contentsOf: repeatElement("0", count: 6 - fraction.count))
            scaled = Int(String(fraction)) ?? 0
        }
        let rate = ExchangeRate(ppm: wholePart * 1_000_000 + scaled)
        guard isValidPPM(rate.ppm) else { throw invalid }
        return rate
    }

    /// ppm → deutsche Schreibweise „0,9234“ (bis 6 Nachkommastellen, Ende-Nullen abgeschnitten).
    public static func format(_ ppm: Int) -> String {
        let whole = ppm / 1_000_000
        var fraction = String(ppm % 1_000_000)
        if fraction.count < 6 { fraction = String(repeating: "0", count: 6 - fraction.count) + fraction }
        guard whole > 0 else {
            let trimmed = String(fraction.reversed().drop(while: { $0 == "0" }).reversed())
            return "0," + trimmed
        }
        return String(whole) + "," + fraction
    }

    private static func isDigit(_ c: Character) -> Bool { c >= "0" && c <= "9" }
}

/// Quelle für Wechselkurse – die modulare Schnittstelle für spätere automatischen Abruf.
/// Heute liefert die App den Kurs vom Nutzer; morgen kann hier ein Abruf (z. B. EZB)
/// stehen, ohne dass Buchungs-Dialog oder Datenbank sich ändern.
public protocol ExchangeRateProviding: Sendable {
    /// Kurs am genannten Tag für die genannte Währung; `nil` wenn unbekannt.
    func rate(currency: Currency, date: CalendarDate) throws -> ExchangeRate?
}