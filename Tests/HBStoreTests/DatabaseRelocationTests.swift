import XCTest
import HBCore
@testable import HBStore

/// Umzug des Datenorts (`DatabaseManager.relocate(to:deleteOriginals:)`):
/// Kopie + Backups am neuen Ort, Zusammenführung bei belegtem Ziel, Löschoption, gespeicherter Ort.
class DatabaseRelocationTests: StoreTestCase {
    private var newDirectory: URL!

    override func setUpWithError() throws {
        UserDefaults.standard.removeObject(forKey: DatabaseManager.directoryDefaultsKey)
        try super.setUpWithError()
        newDirectory = directory.appendingPathComponent("neu", isDirectory: true)
    }

    override func tearDownWithError() throws {
        // Den gespeicherten Ort stets entfernen, damit keine Einstellung in andere Tests durchscheint.
        UserDefaults.standard.removeObject(forKey: DatabaseManager.directoryDefaultsKey)
        newDirectory = nil
        try super.tearDownWithError()
    }

    /// Eine Datenbank mit einer Buchung im angegebenen Ordner (Standardname `haushaltsbuch.sqlite`).
    @discardableResult
    private func database(in directory: URL) throws -> DatabaseManager {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try DatabaseManager(databaseURL: directory.appendingPathComponent("haushaltsbuch.sqlite"))
    }

    // MARK: Umzug in einen leeren Ordner

    func testMoveCopiesDatabaseAndBackups() throws {
        let food = try category("Lebensmittel", .expense)
        try add("2026-05-01", 3300, .expense, food, "Wochenmarkt")
        try manager.backupNow()

        let (relocated, report) = try manager.relocate(to: newDirectory, deleteOriginals: false)

        XCTAssertFalse(report.merged)
        XCTAssertFalse(report.originalsDeleted)
        let bookings = try LedgerService(repository: relocated.ledger, rules: relocated.rules, budgets: relocated.budgets)
            .bookings(year: 2026, month: 5)
        XCTAssertEqual(bookings.count, 1)
        XCTAssertEqual(bookings.first?.description, "Wochenmarkt")
        // Backups wurden mitgenommen.
        let backups = try FileManager.default.contentsOfDirectory(atPath: relocated.backupDirectory.path)
        XCTAssertTrue(backups.contains { $0.hasPrefix("backup-") })
        // Der neue Ort ist gespeichert und wird als Standard erkannt.
        XCTAssertEqual(DatabaseManager.savedDirectory(), newDirectory)
        XCTAssertEqual(DatabaseManager.defaultDirectory(), newDirectory)
        // Die alten Dateien bleiben liegen.
        XCTAssertTrue(FileManager.default.fileExists(atPath: databaseURL.path))
    }

    func testMoveWithDeleteRemovesOldFiles() throws {
        try add("2026-05-02", 700, .income, try category("Gehalt", .income))
        try manager.backupNow()

        let (relocated, report) = try manager.relocate(to: newDirectory, deleteOriginals: true)

        XCTAssertTrue(report.originalsDeleted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: databaseURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.backupDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: relocated.databaseURL.path))
    }

    func testRefusesToMoveIntoTheSameFolder() throws {
        XCTAssertThrowsError(try manager.relocate(to: directory, deleteOriginals: false)) { error in
            guard case LedgerError.invalid = error else { return XCTFail("Falscher Fehlertyp: \(error)") }
        }
        XCTAssertNil(DatabaseManager.savedDirectory())   // nichts verändert
    }

    // MARK: Zusammenführung bei belegtem Ziel

    func testMergesWithDatabaseAtTarget() throws {
        let food = try category("Lebensmittel", .expense)
        try add("2026-06-01", 2500, .expense, food, "Bäckerei")

        // Am Ziel liegt schon eine eigene Datenbank mit einer anderen Buchung.
        let target = try database(in: newDirectory)
        let targetLedger = LedgerService(repository: target.ledger, rules: target.rules, budgets: target.budgets)
        let targetFood = try targetLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try targetLedger.save(BookingDraft(date: CalendarDate(iso: "2026-06-02")!, amountCents: 900, kind: .expense,
                                          categoryID: targetFood.id, description: "Tanken"))

        let (relocated, report) = try manager.relocate(to: newDirectory, deleteOriginals: false)

        XCTAssertTrue(report.merged)
        let bookings = try LedgerService(repository: relocated.ledger, rules: relocated.rules, budgets: relocated.budgets)
            .bookings(year: 2026, month: 6)
        XCTAssertEqual(bookings.count, 2)   // beide Buchungen sind da
        XCTAssertTrue(bookings.contains { $0.description == "Bäckerei" })
        XCTAssertTrue(bookings.contains { $0.description == "Tanken" })
        // Die Zieldatenbank wurde vorher gesichert.
        let backups = try FileManager.default.contentsOfDirectory(atPath: relocated.backupDirectory.path)
        XCTAssertTrue(backups.contains { $0.hasPrefix("vor-umzug-") })
    }

    func testMergedRelocationIsIdempotentForDuplicates() throws {
        // Dieselbe Buchung liegt in beiden Datenbanken – beim Merge wird sie übersprungen.
        let food = try category("Lebensmittel", .expense)
        try add("2026-07-01", 1200, .expense, food, "Pfand")
        let target = try database(in: newDirectory)
        let targetLedger = LedgerService(repository: target.ledger, rules: target.rules, budgets: target.budgets)
        let targetFood = try targetLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try targetLedger.save(BookingDraft(date: CalendarDate(iso: "2026-07-01")!, amountCents: 1200, kind: .expense,
                                          categoryID: targetFood.id, description: "Pfand"))

        let (_, report) = try manager.relocate(to: newDirectory, deleteOriginals: false)

        XCTAssertTrue(report.merged)
        XCTAssertEqual(report.bookingsImported, 0)
        XCTAssertEqual(report.bookingsSkipped, 1)
    }

    // MARK: Standardort

    func testDefaultDirectoryHonorsSavedDirectory() throws {
        UserDefaults.standard.set(newDirectory.path, forKey: DatabaseManager.directoryDefaultsKey)
        XCTAssertEqual(DatabaseManager.defaultDirectory(), newDirectory)
        XCTAssertEqual(DatabaseManager.savedDirectory(), newDirectory)
    }

    func testHasDatabaseChecksStandardFilename() throws {
        XCTAssertFalse(DatabaseManager.hasDatabase(in: newDirectory))
        _ = try database(in: newDirectory)
        XCTAssertTrue(DatabaseManager.hasDatabase(in: newDirectory))
    }
}