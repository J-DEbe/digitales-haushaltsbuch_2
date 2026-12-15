import Foundation

/// Währung einer Buchung. Gespeichert wird der ISO-4217-Code (z. B. „USD“); Hauswährung ist EUR.
public struct Currency: Hashable, Sendable, Codable, Identifiable {
    public let code: String
    public var id: String { code }

    public init(code: String) {
        self.code = code.uppercased()
    }

    /// Hauswährung: Buchungen in EUR haben immer den Einheitskurs (`ExchangeRate.unit`).
    public static let eur = Currency(code: "EUR")

    /// Anzeige-Zeichen; unbekannte Codes zeigen ihren Code.
    public var symbol: String { Self.symbols[code] ?? code }

    /// Auswahl im Buchungs-Dialog. Neuere Währungen einfach hier ergänzen.
    public static let catalog: [Currency] = [
        Currency(code: "EUR"), Currency(code: "USD"), Currency(code: "GBP"),
        Currency(code: "CHF"), Currency(code: "PLN"), Currency(code: "DKK"),
    ]

    private static let symbols: [String: String] = [
        "EUR": "€", "USD": "$", "GBP": "£", "CHF": "CHF", "PLN": "zł", "DKK": "kr.",
    ]
}