import Foundation
import HBCore

/// Öffnet die Datenbank, wendet Migrationen an, legt Backups an und liefert die Repositories.
/// Das ist der einzige Einstiegspunkt in HBStore – die App kennt sonst nichts von SQLite.
public final class DatabaseManager {
    public let databaseURL: URL
    public let backupDirectory: URL
    public let ledger: LedgerRepository
    public let rules: RuleRepository
    public let budgets: BudgetRepository
    public let reportTabs: ReportTabsRepository
    let database: SQLiteDatabase

    /// Öffnet die Datenbankdatei (wird angelegt, falls sie fehlt) und bringt sie auf den neuesten Stand.
    /// Vor dem Update einer bereits benutzten Datenbank entsteht automatisch ein Backup.
    public init(databaseURL: URL) throws {
        self.databaseURL = databaseURL
        let directory = databaseURL.deletingLastPathComponent()
        let backups = directory.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        self.backupDirectory = backups

        let db = try SQLiteDatabase(path: databaseURL.path)
        self.database = db
        self.ledger = SQLiteLedgerRepository(db)
        self.rules = SQLiteRuleRepository(db)
        self.budgets = SQLiteBudgetRepository(db)
        self.reportTabs = SQLiteReportTabsRepository(db)

        try db.migrate { [self] in
            try backup(to: backups.appendingPathComponent("vor-update-\(Self.stamp()).sqlite"))
        }
    }

    // MARK: Standardort

    /// ~/Library/Application Support/DigitalesHaushaltsbuch. Vorrang: Umgebungsvariable
    /// HAUSHALTSBUCH_DATA_DIR, dann der per „Datenort ändern“ gespeicherte Ordner, sonst der Standardort.
    public static func defaultDirectory() -> URL {
        if let override = ProcessInfo.processInfo.environment["HAUSHALTSBUCH_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        if let saved = savedDirectory() { return saved }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("DigitalesHaushaltsbuch", isDirectory: true)
    }

    /// Öffnet die Standarddatenbank. Gibt es noch keine, wird eine leere Datenbank angelegt.
    public static func openDefault() throws -> DatabaseManager {
        let directory = defaultDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appendingPathComponent("haushaltsbuch.sqlite")
        return try DatabaseManager(databaseURL: target)
    }

    // MARK: Backup und Prüfung

    /// Konsistente Kopie der Datenbank (auch während die App läuft). Eine vorhandene Zieldatei wird ersetzt.
    public func backup(to url: URL) throws {
        // Zieldatei und mögliche WAL-Nebendateien entfernen: bleiben verwaiste WAL-Inhalte
        // zurück, würde SQLite beim Öffnen der Kopie versucht, sie wiederherzustellen.
        for path in [url.path, url.path + "-wal", url.path + "-shm"]
            where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.removeItem(atPath: path)
        }
        let path = url.path.replacingOccurrences(of: "'", with: "''")
        try database.exec("VACUUM INTO '\(path)'")
    }

    /// Backup mit Zeitstempel im Backup-Ordner. Gibt den Dateipfad zurück.
    @discardableResult
    public func backupNow() throws -> URL {
        let url = backupDirectory.appendingPathComponent("backup-\(Self.stamp()).sqlite")
        try backup(to: url)
        return url
    }

    /// Legt höchstens ein automatisches Backup pro Tag an und behält die letzten `keep`.
    @discardableResult
    public func autoBackupIfNeeded(keep: Int = 14) throws -> URL? {
        let today = backupDirectory.appendingPathComponent("auto-\(CalendarDate.today.iso).sqlite")
        var created: URL?
        if !FileManager.default.fileExists(atPath: today.path) {
            try backup(to: today)
            created = today
        }
        let autos = try FileManager.default.contentsOfDirectory(atPath: backupDirectory.path)
            .filter { $0.hasPrefix("auto-") && $0.hasSuffix(".sqlite") }
            .sorted()
        for old in autos.dropLast(max(keep, 1)) {
            try? FileManager.default.removeItem(at: backupDirectory.appendingPathComponent(old))
        }
        return created
    }

    /// Löscht sämtliche Daten (Buchungen, Kategorien, Stichwort-Regeln, Budgets und
    /// Einstellungen) und bringt die App auf den leeren Startzustand einer frischen
    /// Installation. Vorher wird eine Sicherung in `folder` abgelegt – die App liest in
    /// diesem Ordner nie selbst; zurückholen lässt sich die Datei per Import.
    @discardableResult
    public func resetEverything(backupTo folder: URL) throws -> URL {
        let backupURL = folder.appendingPathComponent("vor-dem-Neustart-\(Self.stamp()).sqlite")
        try backup(to: backupURL)
        try database.transaction {
            // Reihenfolge wegen der Fremdschlüssel (RESTRICT): Kinder zuerst, dann Eltern.
            // Die Stichwort-Regeln verschwinden automatisch mit den Kategorien (CASCADE).
            try database.exec("DELETE FROM budgets")
            try database.exec("DELETE FROM budget_policies")
            try database.exec("DELETE FROM transactions")
            try database.exec("DELETE FROM categories")
            // Einstellungen zurück auf die Startwerte (wie bei einer frischen Datenbank).
            try database.exec("DELETE FROM settings")
            try database.exec("INSERT INTO settings(key, value) VALUES('currency', 'EUR'), ('fiscal_year_start_month', '1')")
        }
        return backupURL
    }

    /// `true`, wenn SQLite die Datei als intakt meldet.
    public func integrityCheck() throws -> Bool {
        try database.query("PRAGMA integrity_check") { $0.text(0) } == ["ok"]
    }

    /// Zeitstempel für Backup-Dateinamen (auch für den Import verwendet).
    static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: Date())
    }
}
