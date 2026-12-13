import Foundation

/// Einziger Fehlertyp des Programms. `errorDescription` ist für Anwender gedacht (Deutsch).
public enum LedgerError: LocalizedError, Equatable {
    /// Eingabe ist fachlich ungültig.
    case invalid(String)
    /// Die Datenbank hat einen Fehler gemeldet.
    case database(String)

    public var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .database(let message): return "Datenbankfehler: \(message)"
        }
    }
}
