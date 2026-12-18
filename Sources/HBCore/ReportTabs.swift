import Foundation

/// Kategorie-Auswahl eines Auswertungs-Tabs: alle Kategorien, alle bis auf bestimmte,
/// oder nur bestimmte. Kategorien werden über ihre ID angesprochen – Umbenennen bleibt
/// gültig, gelöschte IDs werden beim Anwenden einfach ignoriert.
public enum ReportCategoryScope: Hashable, Sendable, Codable {
    case all
    case excluding(categoryIDs: Set<Int64>)
    case only(categoryIDs: Set<Int64>)
}

/// Ein Tab der Ansicht „Auswertungen“: Name und Kategorie-Auswahl. Die Tab-Liste wird
/// komplett als JSON-Dokument in der Datenbank gespeichert (settings-Tabelle, Schlüssel
/// `report_tabs`). Sie liegt damit bei den Haushaltsdaten: Backups decken sie ab, sie
/// zieht mit der Datenbankdatei (Umzug des Datenorts) und „Alles löschen“ setzt sie zurück.
public struct ReportTab: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var name: String
    public var scope: ReportCategoryScope

    public init(id: UUID = UUID(), name: String, scope: ReportCategoryScope) {
        self.id = id
        self.name = name
        self.scope = scope
    }

    /// Der Tab, der automatisch angelegt wird, solange noch keine Tabs existieren.
    public static func makeDefault() -> ReportTab {
        ReportTab(name: "Alle Kategorien", scope: .all)
    }
}

extension YearlyReport {
    /// Wendet die Kategorie-Auswahl eines Tabs auf den Bericht an: unbeteiligte Zeilen
    /// entfallen, alle Summen (Einnahmen, Ausgaben, Saldo) rechnen sich über die
    /// verbleibenden Zeilen neu. Unbekannte Kategorie-IDs werden ignoriert.
    public func applying(_ scope: ReportCategoryScope) -> YearlyReport {
        switch scope {
        case .all:
            return self
        case let .excluding(categoryIDs):
            return YearlyReport(year: year, rows: rows.filter { !categoryIDs.contains($0.categoryID) })
        case let .only(categoryIDs):
            return YearlyReport(year: year, rows: rows.filter { categoryIDs.contains($0.categoryID) })
        }
    }

    /// Ob der Bericht Einnahmen-Zeilen enthält – entscheidet, ob die Summenzeile
    /// „Einnahmen gesamt“ (und der Abschnitt in der Kopfzeile) überhaupt erscheint.
    public var hasIncomeRows: Bool { rows.contains { $0.kind == .income } }

    /// Ob der Bericht Ausgaben-Zeilen enthält – entscheidet, ob die Summenzeile
    /// „Ausgaben gesamt“ (und der Abschnitt in der Kopfzeile) überhaupt erscheint.
    public var hasExpenseRows: Bool { rows.contains { $0.kind == .expense } }
}

/// Speicherung der Report-Tabs. HBCore definiert die Schnittstelle, HBStore implementiert
/// sie (JSON-Dokument in der settings-Tabelle). Die App hängt nur an diesem Protokoll –
/// die Speicherung lässt sich jederzeit tauschen, ohne dass Ansicht oder Fachlogik sich ändern.
public protocol ReportTabsRepository {
    /// Alle gespeicherten Tabs, in storage order; leer, wenn noch keine gespeichert sind.
    func loadTabs() throws -> [ReportTab]
    /// Ersetzt die gesamte Tab-Liste (alles oder nichts).
    func saveTabs(_ tabs: [ReportTab]) throws
}