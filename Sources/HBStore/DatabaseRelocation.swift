import Foundation
import HBCore

/// Ergebnis eines Umzugs (`relocate(to:deleteOriginals:)`).
public struct DatabaseRelocationReport {
    /// true, wenn am Zielplatz schon eine Datenbank lag und sie zusammengeführt wurde.
    public let merged: Bool
    /// Neu übernommene Buchungen (nur relevant, wenn `merged`).
    public let bookingsImported: Int
    /// Übersprungene, bereits gleiche Buchungen (nur relevant, wenn `merged`).
    public let bookingsSkipped: Int
    /// true, wenn die Dateien am bisherigen Ort gelöscht werden konnten (wenn gewünscht).
    public let originalsDeleted: Bool

    public init(merged: Bool, bookingsImported: Int, bookingsSkipped: Int, originalsDeleted: Bool) {
        self.merged = merged
        self.bookingsImported = bookingsImported
        self.bookingsSkipped = bookingsSkipped
        self.originalsDeleted = originalsDeleted
    }
}

/// Ändert den Ort der Datenbank („Datenort ändern“ in der App).
/// Die App bekommt den neuen `DatabaseManager` zurück und kann sofort weiterarbeiten.
extension DatabaseManager {
    /// Schlüssel in `UserDefaults`, unter dem der gewählte Ordner gespeichert wird.
    static let directoryDefaultsKey = "dataDirectory"

    /// true, wenn der Ort per Umgebungsvariable `HAUSHALTSBUCH_DATA_DIR` festgelegt ist
    /// (die App kann ihn dann nicht selbst ändern).
    public static var isDirectoryLockedByEnvironment: Bool {
        !(ProcessInfo.processInfo.environment["HAUSHALTSBUCH_DATA_DIR"]?.isEmpty ?? true)
    }

    /// Der per `relocate(to:deleteOriginals:)` gespeicherte Ordner, falls vorhanden.
    public static func savedDirectory() -> URL? {
        guard let saved = UserDefaults.standard.string(forKey: directoryDefaultsKey), !saved.isEmpty else { return nil }
        return URL(fileURLWithPath: (saved as NSString).expandingTildeInPath, isDirectory: true)
    }

    /// true, wenn der Ordner bereits eine Datenbank dieser App enthält.
    public static func hasDatabase(in directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("haushaltsbuch.sqlite").path)
    }

    /// Zieht die Datenbank in einen anderen Ordner – oder führt sie mit einer dort vorhandenen
    /// Datenbank zusammen, bevor sie dorthin zieht.
    ///
    /// - Leerer Zielordner: Die Datenbank (inkl. Backups) wird als konsistente Kopie dorthin
    ///   gebracht und geprüft. Das Original bleibt liegen, außer `deleteOriginals` ist true.
    /// - Belegter Zielordner (dort liegt schon `haushaltsbuch.sqlite`): Die Daten beider
    ///   Datenbanken werden zusammengeführt (wie bei `importDatabase(from:)`); die Ziel-Datenbank
    ///   wird vorher als Backup gesichert. Die zusammengeführte Datenbank liegt danach am Ziel.
    /// - Erst wenn die Kopie am Ziel geöffnet und geprüft ist, wird der neue Ort gespeichert.
    ///
    /// Gibt den geprüften `DatabaseManager` am neuen Ort und den Bericht zurück.
    public func relocate(to directory: URL, deleteOriginals: Bool) throws -> (DatabaseManager, DatabaseRelocationReport) {
        let targetDirectory = directory.resolvingSymlinksInPath().standardizedFileURL
        let currentDirectory = databaseURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard targetDirectory != currentDirectory else {
            throw LedgerError.invalid("Die Datenbank liegt bereits in diesem Ordner.")
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: targetDirectory.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            throw LedgerError.invalid("„\(targetDirectory.path)“ ist kein Ordner.")
        }
        let targetDB = targetDirectory.appendingPathComponent("haushaltsbuch.sqlite")

        var merged = false
        var bookingsImported = 0, bookingsSkipped = 0

        if Self.hasDatabase(in: targetDirectory) {
            // Ziel ist belegt: Zieldatenbank (inkl. WAL-Dateien) sichern, dann zusammenführen.
            let targetBackups = targetDirectory.appendingPathComponent("backups", isDirectory: true)
            try FileManager.default.createDirectory(at: targetBackups, withIntermediateDirectories: true)
            try Self.copyDatabaseWithSidecars(from: targetDB,
                                              to: targetBackups.appendingPathComponent("vor-umzug-\(Self.stamp()).sqlite"))
            // importDatabase() sichert die aktuelle Datenbank zusätzlich vor dem Merge.
            let report = try importDatabase(from: targetDB)
            merged = true
            bookingsImported = report.bookingsImported
            bookingsSkipped = report.bookingsSkipped
        }

        // Konsistente Kopie der (ggf. zusammengeführten) Datenbank an den Zielplatz.
        try FileManager.default.createDirectory(at: targetDirectory, withIntermediateDirectories: true)
        try backup(to: targetDB)
        try copyBackups(into: targetDirectory)

        // Prüfen, bevor der neue Ort gilt: Die Kopie muss öffnen und intakt sein.
        let relocated = try DatabaseManager(databaseURL: targetDB)
        guard try relocated.integrityCheck() else {
            throw LedgerError.database("Die Kopie am neuen Ort ist nicht intakt. Die Datenbank am bisherigen Ort bleibt unverändert.")
        }

        UserDefaults.standard.set(targetDirectory.path, forKey: Self.directoryDefaultsKey)

        var originalsDeleted = false
        if deleteOriginals {
            originalsDeleted = Self.removeOldFiles(databaseURL: databaseURL, backupDirectory: backupDirectory)
        }
        return (relocated, DatabaseRelocationReport(merged: merged, bookingsImported: bookingsImported,
                                                    bookingsSkipped: bookingsSkipped, originalsDeleted: originalsDeleted))
    }

    // MARK: Hilfsfunktionen

    /// Kopiert eine Datenbankdatei inkl. möglicherweise vorhandener WAL-/SHM-Nebendateien.
    private static func copyDatabaseWithSidecars(from source: URL, to destination: URL) throws {
        try FileManager.default.copyItem(at: source, to: destination)
        for sidecar in ["-wal", "-shm"] where FileManager.default.fileExists(atPath: source.path + sidecar) {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: source.path + sidecar),
                                             to: URL(fileURLWithPath: destination.path + sidecar))
        }
    }

    /// Kopiert den Backup-Ordner in den Zielordner (vorhandene Dateien bleiben erhalten).
    private func copyBackups(into targetDirectory: URL) throws {
        let targetBackups = targetDirectory.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: targetBackups, withIntermediateDirectories: true)
        for name in try FileManager.default.contentsOfDirectory(atPath: backupDirectory.path) {
            let destination = targetBackups.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            try FileManager.default.copyItem(at: backupDirectory.appendingPathComponent(name), to: destination)
        }
    }

    /// Löscht die Datenbank am bisherigen Ort (inkl. WAL-Dateien und Backup-Ordner).
    /// true, wenn alles gelöscht werden konnte.
    private static func removeOldFiles(databaseURL: URL, backupDirectory: URL) -> Bool {
        var ok = true
        let candidates = [databaseURL,
                          URL(fileURLWithPath: databaseURL.path + "-wal"),
                          URL(fileURLWithPath: databaseURL.path + "-shm"),
                          backupDirectory]
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            do { try FileManager.default.removeItem(at: url) } catch { ok = false }
        }
        return ok
    }
}