import XCTest
import HBCore
@testable import HBStore

/// Schema, Migrationen, Schutzregeln und Backups.
final class DatabaseTests: StoreTestCase {
    func testMigratingTwiceChangesNothing() throws {
        let before = try ledger.categories(includeInactive: true).count
        manager = nil; ledger = nil; budgets = nil
        try openManager()
        XCTAssertEqual(try ledger.categories(includeInactive: true).count, before)
        XCTAssertTrue(try manager.integrityCheck())
    }

    /// Schema und Daten, wie eine frühere App-Version sie angelegt hat.
    func testOldDatabaseIsUpgradedWithoutDataLoss() throws {
        manager = nil; ledger = nil; budgets = nil
        let legacy = directory.appendingPathComponent("legacy.sqlite")
        do {
            let db = try SQLiteDatabase(path: legacy.path)
            try db.exec("CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)")
            try db.exec(Migrations.v1)
            try db.exec(Migrations.v2)
            try db.exec("INSERT INTO schema_migrations VALUES(1, 'x'), (2, 'x')")
            // Kategorien werden explizit angelegt (früher kam ihr IDs aus den alten Standarddaten).
            try db.run("INSERT INTO categories(name, type) VALUES('Lebensmittel', 'expense')")
            let foodID = db.lastInsertRowID
            try db.run("INSERT INTO categories(name, type) VALUES('Gehalt', 'income')")
            let salaryID = db.lastInsertRowID
            try db.run("""
                INSERT INTO transactions(date, amount_cents, type, category_id, description, created_at, updated_at)
                VALUES('2026-11-03', 4250, 'expense', ?, 'REWE Einkauf', 'x', 'x')
                """, [foodID])
            try db.run("""
                INSERT INTO transactions(date, amount_cents, type, category_id, description, created_at, updated_at)
                VALUES('2026-11-01', 300000, 'income', ?, '', 'x', 'x')
                """, [salaryID])
        }
        let upgraded = try DatabaseManager(databaseURL: legacy)
        let service = LedgerService(repository: upgraded.ledger, rules: upgraded.rules, budgets: upgraded.budgets)
        XCTAssertEqual(try service.bookings(year: 2026, month: 11).count, 2)
        XCTAssertEqual(try service.totals(year: 2026, month: 11).balance, 300_000 - 4250)
        let backups = try FileManager.default.contentsOfDirectory(atPath: upgraded.backupDirectory.path)
        XCTAssertTrue(backups.contains { $0.hasPrefix("vor-update-") }, "Vor dem Update muss ein Backup entstehen")
    }

    /// Migration v8: Gleichnamige Einnahme-/Ausgabe-Kategorien werden auf die
    /// niedrigste ID zusammengelegt, Buchungen wechseln dorthin, der Name ist
    /// danach global eindeutig.
    func testMigrationV8MergesSameNamedCategories() throws {
        manager = nil; ledger = nil; budgets = nil
        let legacy = directory.appendingPathComponent("legacy-v8.sqlite")
        var expenseID: Int64 = 0
        do {
            let db = try SQLiteDatabase(path: legacy.path)
            try db.exec("CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)")
            try db.exec(Migrations.v1)
            try db.exec(Migrations.v2)
            try db.exec("INSERT INTO schema_migrations VALUES(1, 'x'), (2, 'x')")
            try db.run("INSERT INTO categories(name, type) VALUES('Nebenkosten', 'expense')")
            expenseID = db.lastInsertRowID
            try db.run("INSERT INTO categories(name, type) VALUES('Nebenkosten', 'income')")
            let incomeID = db.lastInsertRowID
            try db.run("INSERT INTO transactions(date, amount_cents, type, category_id, description, created_at, updated_at) VALUES('2026-01-01', 1000, 'expense', ?, '', 'x', 'x')", [expenseID])
            try db.run("INSERT INTO transactions(date, amount_cents, type, category_id, description, created_at, updated_at) VALUES('2026-01-02', 400, 'income', ?, '', 'x', 'x')", [incomeID])
        }
        let upgraded = try DatabaseManager(databaseURL: legacy)
        let service = LedgerService(repository: upgraded.ledger, rules: upgraded.rules, budgets: upgraded.budgets)
        let categories = try service.categories(includeInactive: true)
        XCTAssertEqual(categories.map(\.name), ["Nebenkosten"])
        XCTAssertEqual(categories.first?.id, expenseID, "Niedrigste ID bleibt erhalten")
        XCTAssertEqual(try service.bookings(year: 2026, month: 1).map(\.categoryID), [expenseID, expenseID])
        XCTAssertThrowsError(try service.addCategory(name: "nebenkosten"))
    }

    func testDatabaseRejectsBadWritesEvenWithoutForeignKeyPragma() throws {
        let income = try category("Gehalt"), expense = try category("Lebensmittel")
        let raw = try SQLiteDatabase(path: databaseURL.path)
        try raw.exec("PRAGMA foreign_keys = OFF")   // wie ein fremdes Programm
        let insert = "INSERT INTO transactions(date, amount_cents, type, category_id, created_at, updated_at) VALUES(?, ?, ?, ?, 'x', 'x')"
        XCTAssertThrowsError(try raw.run(insert, ["gestern", 5, "expense", expense.id]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-02-30", 5, "expense", expense.id]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 0, "expense", expense.id]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 5, "expense", 99999]))
        XCTAssertNoThrow(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id]))
        XCTAssertNoThrow(try raw.run(insert, ["2026-12-11", 5, "expense", income.id]))   // Art gehört zur Buchung, nicht zur Kategorie
        XCTAssertThrowsError(try raw.run("DELETE FROM categories WHERE id = ?", [expense.id]))   // hat Buchungen
    }

    /// Spalten `currency`/`rate_ppm` sind durch CHECK-Regeln geschützt – auch für fremde Programme.
    func testCurrencyColumnsRejectBadValues() throws {
        let expense = try category("Lebensmittel")
        let raw = try SQLiteDatabase(path: databaseURL.path)
        try raw.exec("PRAGMA foreign_keys = OFF")
        let insert = """
            INSERT INTO transactions(date, amount_cents, type, category_id, currency, rate_ppm, created_at, updated_at)
            VALUES(?, ?, ?, ?, ?, ?, 'x', 'x')
            """
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id, "usd", 923456]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id, "EU", 923456]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id, "EURO", 923456]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id, "USD", 0]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id, "USD", -1]))
        XCTAssertThrowsError(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id, "USD", 100_000_001]))
        XCTAssertNoThrow(try raw.run(insert, ["2026-12-11", 5, "expense", expense.id, "USD", 923456]))
        // Ohne die neuen Spalten gilt der Standard: EUR mit Einheitskurs.
        let legacy = "INSERT INTO transactions(date, amount_cents, type, category_id, created_at, updated_at) VALUES(?, ?, ?, ?, 'x', 'x')"
        XCTAssertNoThrow(try raw.run(legacy, ["2026-12-12", 5, "expense", expense.id]))
        let row = try raw.query("SELECT currency, rate_ppm FROM transactions WHERE date = '2026-12-12'", []) { ($0.text(0), $0.int(1)) }.first
        XCTAssertEqual(row?.0, "EUR")
        XCTAssertEqual(row?.1, 1_000_000)
    }

    /// Migration 6: Altbuchungen werden EUR mit Einheitskurs – ihre Beträge bleiben unverändert.
    func testForeignCurrencyMigrationLeavesOldBookingsUnchanged() throws {
        manager = nil; ledger = nil; budgets = nil
        let legacy = directory.appendingPathComponent("legacy.sqlite")
        do {
            let db = try SQLiteDatabase(path: legacy.path)
            try db.exec("CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)")
            try db.exec(Migrations.v1)
            try db.exec(Migrations.v2)
            try db.exec("INSERT INTO schema_migrations VALUES(1, 'x'), (2, 'x')")
            try db.run("INSERT INTO categories(name, type) VALUES('Lebensmittel', 'expense')")
            let foodID = db.lastInsertRowID
            try db.run("""
                INSERT INTO transactions(date, amount_cents, type, category_id, description, created_at, updated_at)
                VALUES('2026-11-03', 4250, 'expense', ?, 'REWE Einkauf', 'x', 'x')
                """, [foodID])
        }
        let upgraded = try DatabaseManager(databaseURL: legacy)
        let raw = try SQLiteDatabase(path: legacy.path)
        let row = try raw.query("SELECT currency, rate_ppm FROM transactions", []) { ($0.text(0), $0.int(1)) }.first
        XCTAssertEqual(row?.0, "EUR")
        XCTAssertEqual(row?.1, 1_000_000)
        let service = LedgerService(repository: upgraded.ledger, rules: upgraded.rules, budgets: upgraded.budgets)
        XCTAssertEqual(try service.totals(year: 2026, month: 11).expense, 4250, "Effectiv-Betrag unverändert")
    }

    func testBackupRoundTrip() throws {
        let food = try category("Lebensmittel")
        try add("2026-05-01", 100, .expense, food)
        let copy = directory.appendingPathComponent("sicherung.sqlite")
        try manager.backup(to: copy)
        try add("2026-05-02", 200, .expense, food)

        let restored = try DatabaseManager(databaseURL: copy)
        let service = LedgerService(repository: restored.ledger, rules: restored.rules, budgets: restored.budgets)
        XCTAssertEqual(try service.bookings().map(\.amountCents), [100])
        XCTAssertTrue(try restored.integrityCheck())
        try manager.backup(to: copy)   // vorhandene Zieldatei wird ersetzt
    }

    func testAutoBackupHappensOncePerDayAndKeepsOnlyRecentOnes() throws {
        XCTAssertNotNil(try manager.autoBackupIfNeeded(keep: 3))
        XCTAssertNil(try manager.autoBackupIfNeeded(keep: 3))
        for day in ["2020-01-01", "2020-01-02", "2020-01-03", "2020-01-04"] {
            FileManager.default.createFile(atPath: manager.backupDirectory.appendingPathComponent("auto-\(day).sqlite").path, contents: Data())
        }
        try manager.autoBackupIfNeeded(keep: 3)
        let autos = try FileManager.default.contentsOfDirectory(atPath: manager.backupDirectory.path).filter { $0.hasPrefix("auto-") }
        XCTAssertEqual(autos.count, 3)
    }

    // MARK: Von vorn beginnen (alles löschen)

    /// „Alles löschen" entfernt sämtliche Daten inkl. Einstellungen und legt vorher eine
    /// Sicherung in den gewählten Ordner – dort bleibt sie liegen (die App liest nie dort).
    func testResetEverythingWipesDataAndLeavesBackup() throws {
        let food = try category("Lebensmittel")
        _ = try category("Gehalt")
        try add("2026-12-01", 4250, .expense, food, "REWE")
        let trashed = try add("2026-12-02", 100, .expense, food, "Alt")
        try ledger.moveToTrash(id: trashed)
        try ledger.addRule(keyword: "rewe", categoryID: food.id)
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 500, count: 12))
        try manager.database.run("UPDATE settings SET value = 'USD' WHERE key = 'currency'")

        let folder = directory.appendingPathComponent("meine-sicherung", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backupURL = try manager.resetEverything(backupTo: folder)
        XCTAssertTrue(backupURL.lastPathComponent.hasPrefix("vor-dem-Neustart-"))

        // Alles ist weg – auch die Stichwort-Regeln (CASCADE) und die Einstellungen (Startwerte).
        XCTAssertTrue(try ledger.categories(includeInactive: true).isEmpty)
        XCTAssertTrue(try ledger.rules().isEmpty)
        XCTAssertTrue(try manager.budgets.budgets(year: 2026).isEmpty)
        let settings = try manager.database.query("SELECT key, value FROM settings ORDER BY key") { "\($0.text(0))=\($0.text(1))" }
        XCTAssertEqual(settings, ["currency=EUR", "fiscal_year_start_month=1"])

        // Die Sicherung hält die alten Daten – wiederherstellbar per Import.
        let backup = try SQLiteDatabase(path: backupURL.path)
        XCTAssertEqual(try backup.query("SELECT COUNT(*) FROM transactions") { $0.int(0) }, [2])
        XCTAssertEqual(try backup.query("SELECT COUNT(*) FROM categories") { $0.int(0) }, [2])
        XCTAssertEqual(try backup.query("SELECT COUNT(*) FROM category_rules") { $0.int(0) }, [1])
        XCTAssertEqual(try backup.query("SELECT COUNT(*) FROM budgets") { $0.int(0) }, [12])

        // Die App arbeitet nach dem Löschen nahtlos weiter.
        try add("2026-12-03", 700, .expense, try category("Sonstiges"))
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 12).count, 1)

        // Weder die automatische Backup-Pflege noch ein zweites Backup berühren die Sicherung.
        try manager.autoBackupIfNeeded()
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
    }

    /// Auch auf einer leeren Datenbank gelingt das Zurücksetzen (Sicherung entsteht trotzdem).
    func testResetEverythingOnEmptyDatabaseStillBacksUp() throws {
        let folder = directory.appendingPathComponent("sicherung", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backupURL = try manager.resetEverything(backupTo: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertTrue(try ledger.categories().isEmpty)
    }
}
