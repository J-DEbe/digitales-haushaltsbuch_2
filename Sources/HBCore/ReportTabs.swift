import Foundation

/// Kategorie-Auswahl eines Auswertungs-Tabs: alle Kategorien, alle bis auf bestimmte,
/// oder nur bestimmte. Kategorien werden über ihre ID angesprochen – Umbenennen bleibt
/// gültig, gelöschte IDs werden beim Anwenden einfach ignoriert.
public enum ReportCategoryScope: Hashable, Sendable, Codable {
    case all
    case excluding(categoryIDs: Set<Int64>)
    case only(categoryIDs: Set<Int64>)
}

/// Anzeigart eines Auswertungs-Tabs: Tabelle oder eines der beiden Diagramme.
/// Wird pro Tab gemerkt und mit den Tabs zusammen gespeichert.
public enum ReportTabDisplay: String, CaseIterable, Hashable, Sendable, Codable {
    case table
    case monthlyChart     // Diagramm: Monatsverlauf des gewählten Jahres
    case yearlyChart      // Diagramm: ein Punkt je Jahr, plus Prognose
}

/// Ein Tab der Ansicht „Auswertungen“: Name und Kategorie-Auswahl. Die Tab-Liste wird
/// komplett als JSON-Dokument in der Datenbank gespeichert (settings-Tabelle, Schlüssel
/// `report_tabs`). Sie liegt damit bei den Haushaltsdaten: Backups decken sie ab, sie
/// zieht mit der Datenbankdatei (Umzug des Datenorts) und „Alles löschen“ setzt sie zurück.
public struct ReportTab: Identifiable, Hashable, Sendable, Codable {
    public let id: UUID
    public var name: String
    public var scope: ReportCategoryScope
    /// Anzeigart; ältere gespeicherte Tabs ohne dieses Feld gelten als Tabelle.
    public var display: ReportTabDisplay

    public init(id: UUID = UUID(), name: String, scope: ReportCategoryScope,
                display: ReportTabDisplay = .table) {
        self.id = id
        self.name = name
        self.scope = scope
        self.display = display
    }

    // Explizites Codable: `display` fehlte in früher gespeicherten Dokumenten;
    // beim Decode gilt dann .table, damit bestehende Tabs unverändert laden.
    private enum CodingKeys: String, CodingKey { case id, name, scope, display }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        scope = try container.decode(ReportCategoryScope.self, forKey: .scope)
        display = try container.decodeIfPresent(ReportTabDisplay.self, forKey: .display) ?? .table
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(scope, forKey: .scope)
        try container.encode(display, forKey: .display)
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

    /// Ob der Bericht Einnahmen enthält – entscheidet, ob die Summenzeile
    /// „Einnahmen gesamt“ (und der Abschnitt in der Kopfzeile) überhaupt erscheint.
    public var hasIncomeRows: Bool { rows.contains { $0.incomeMonths.contains { $0 != 0 } } }

    /// Ob der Bericht Ausgaben enthält – entscheidet, ob die Summenzeile
    /// „Ausgaben gesamt“ (und der Abschnitt in der Kopfzeile) überhaupt erscheint.
    public var hasExpenseRows: Bool { rows.contains { $0.expenseMonths.contains { $0 != 0 } } }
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