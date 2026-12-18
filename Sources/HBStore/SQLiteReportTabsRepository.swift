import Foundation
import HBCore

/// Speichert die Report-Tab-Liste als JSON-Dokument in der bestehenden `settings`-Tabelle
/// (Schlüssel `report_tabs`). Keine eigene Tabelle nötig: Die Tabs werden immer komplett
/// gelesen und geschrieben, und die settings-Tabelle ist das allgemeine Regal der
/// Datenbank für App-Konfiguration. Ein unleserliches Dokument gilt als „keine Tabs“
/// (die Ansicht legt dann den Standard-Tab an) statt eines Fehlerfensters.
final class SQLiteReportTabsRepository: ReportTabsRepository {
    static let settingsKey = "report_tabs"

    private let db: SQLiteDatabase

    init(_ db: SQLiteDatabase) { self.db = db }

    func loadTabs() throws -> [ReportTab] {
        let values = try db.query("SELECT value FROM settings WHERE key = ?", [Self.settingsKey]) { $0.text(0) }
        guard let json = values.first, !json.isEmpty,
              let data = json.data(using: .utf8),
              let tabs = try? JSONDecoder().decode([ReportTab].self, from: data) else { return [] }
        return tabs
    }

    func saveTabs(_ tabs: [ReportTab]) throws {
        let data = try JSONEncoder().encode(tabs)
        let json = String(data: data, encoding: .utf8) ?? "[]"
        try db.run("INSERT OR REPLACE INTO settings(key, value) VALUES(?, ?)", [Self.settingsKey, json])
    }
}