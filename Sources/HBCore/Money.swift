import Foundation

/// Geldbeträge sind überall ganze Cent (`Int`). Dieses Enum formatiert und liest nur Eingaben.
public enum Money {

    /// 123456 -> "1.234,56 €"
    public static func format(_ cents: Int, symbol: Bool = true) -> String {
        let magnitude = cents.magnitude
        let euros = String(magnitude / 100)
        let rest = magnitude % 100
        var grouped = ""
        for (offset, character) in euros.reversed().enumerated() {
            if offset > 0 && offset % 3 == 0 { grouped.append(".") }
            grouped.append(character)
        }
        let text = (cents < 0 ? "-" : "") + String(grouped.reversed()) + "," + (rest < 10 ? "0" : "") + String(rest)
        return symbol ? text + " €" : text
    }

    /// Liest "1.234,56", "12,5", "1234.56", "-9,99 €" als Cent.
    /// Ein einzelner Punkt mit genau drei Nachkommastellen ("1.234") gilt als Tausendertrenner.
    public static func parse(_ text: String) throws -> Int {
        let invalid = LedgerError.invalid("„\(text.trimmingCharacters(in: .whitespacesAndNewlines))“ ist kein gültiger Betrag.")
        var s = text.replacingOccurrences(of: "€", with: "").replacingOccurrences(of: "EUR", with: "")
        s.removeAll(where: { $0.isWhitespace })
        guard !s.isEmpty else { throw LedgerError.invalid("Bitte einen Betrag eingeben.") }

        var sign = 1
        if let first = s.first, first == "+" || first == "-" {
            sign = (first == "-") ? -1 : 1
            s.removeFirst()
        }
        if let comma = s.lastIndex(of: ","), let dot = s.lastIndex(of: ".") {
            if comma > dot {   // 1.234,56
                s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {           // 1,234.56
                s = s.replacingOccurrences(of: ",", with: "")
            }
        } else if s.contains(",") {
            s = s.replacingOccurrences(of: ",", with: ".")
        } else if isThousandsGrouped(s) {
            s = s.replacingOccurrences(of: ".", with: "")
        }

        let parts = s.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count <= 2, parts.allSatisfy({ isDigits($0) }), parts[0].count <= 12,
              let euros = Int(parts[0]) else { throw invalid }

        let fraction = Array(parts.count == 2 ? parts[1].prefix(3) : "")
        var cents = euros * 100
        if fraction.count >= 1, let tens = Int(String(fraction[0])) { cents += tens * 10 }
        if fraction.count >= 2, let ones = Int(String(fraction[1])) { cents += ones }
        if fraction.count >= 3, let third = Int(String(fraction[2])), third >= 5 { cents += 1 }  // kaufmännisch runden
        return sign * cents
    }

    private static func isThousandsGrouped(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, let first = parts.first, (1...3).contains(first.count), isDigits(first) else { return false }
        return parts.dropFirst().allSatisfy { $0.count == 3 && isDigits($0) }
    }

    private static func isDigits(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0 >= "0" && $0 <= "9" }
    }
}
