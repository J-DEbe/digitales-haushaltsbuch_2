import XCTest
import HBCore
@testable import HBStore

/// Import einer bestehenden Datenbank in die aktuelle (`DatabaseManager.importDatabase(from:)`):
/// Zusammenführung, Dubletten, Papierkorb, Altversionen, Ablehnung fremder Dateien.
class DatabaseImportTests: StoreTestCase {
    /// Eine zweite Datenbank als Import-Quelle, im selben Testordner.
    private var sourceManager: DatabaseManager!
    private var sourceLedger: LedgerService!
    private var sourceURL: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        sourceURL = directory.appendingPathComponent("source.sqlite")
        sourceManager = try DatabaseManager(databaseURL: sourceURL)
        sourceLedger = LedgerService(repository: sourceManager.ledger, rules: sourceManager.rules, budgets: sourceManager.budgets)
    }

    override func tearDownWithError() throws {
        sourceManager = nil
        sourceLedger = nil
        try super.tearDownWithError()
    }

    @discardableResult
    private func addSourceBooking(_ iso: String = "2026-04-01", _ cents: Int = 1000, _ kind: Kind = .income,
                                  category: String = "Gehalt", description: String = "",
                                  person: String = "") throws -> Int64 {
        let cat = try XCTUnwrap(sourceLedger.ensureCategory(name: category, kind: kind))
        return try sourceLedger.save(BookingDraft(date: CalendarDate(iso: iso)!, amountCents: cents, kind: kind,
                                                  categoryID: cat.id, description: description, person: person))
    }

    // MARK: Zusammenführung

    func testImportMergesBookingsAndCategories() throws {
        let hobbys = try XCTUnwrap(sourceLedger.ensureCategory(name: "Hobbys", kind: .expense))
        try sourceLedger.save(BookingDraft(date: CalendarDate(iso: "2026-03-05")!, amountCents: 4200, kind: .expense,
                                           categoryID: hobbys.id, description: "Kurse", person: "Kind"))
        // „Lebensmittel“ existiert in beiden Datenbanken und wird über den Namen wiederverwendet.
        let food = try sourceLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try sourceLedger.save(BookingDraft(date: CalendarDate(iso: "2026-03-06")!, amountCents: 1500, kind: .expense,
                                           categoryID: food.id, description: "Edeka"))
        _ = try ledger.ensureCategory(name: "Lebensmittel", kind: .expense)   // dieselbe Kategorie im Ziel

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.bookingsImported, 2)
        XCTAssertEqual(report.categoriesAdded, 1)   // nur „Hobbys“ ist neu
        let targetHobbys = try XCTUnwrap(ledger.categories(kind: .expense).first { $0.name == "Hobbys" })
        let bookings = try ledger.bookings(year: 2026, month: 3)
        XCTAssertEqual(bookings.count, 2)
        XCTAssertTrue(bookings.contains { $0.categoryID == targetHobbys.id && $0.person == "Kind" && $0.amountCents == 4200 })
        XCTAssertEqual(try ledger.totals(year: 2026, month: 3).expense, 5700)
    }

    /// Der Hauptanwendungsfall des Imports: Eine **leere** Datenbank übernimmt alle
    /// Kategorien der Quelle – Name, Art und Aktiv-Status – auch solchen ohne Buchungen.
    func testEmptyDatabaseAdoptsAllSourceCategories() throws {
        let groceries = try sourceLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        _ = try sourceLedger.ensureCategory(name: "Gehalt", kind: .income)
        _ = try sourceLedger.ensureCategory(name: "Hobbys", kind: .expense)   // ohne Buchungen
        try sourceLedger.save(BookingDraft(date: CalendarDate(iso: "2026-04-01")!, amountCents: 1500, kind: .expense,
                                           categoryID: groceries.id, description: "Edeka"))
        try sourceLedger.setCategoryActive(id: groceries.id, isActive: false)

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.categoriesAdded, 3)
        XCTAssertEqual(report.bookingsImported, 1)
        let targetCategories = try ledger.categories(includeInactive: true)
        XCTAssertEqual(Set(targetCategories.map(\.name)), ["Lebensmittel", "Gehalt", "Hobbys"])
        let food = try XCTUnwrap(targetCategories.first { $0.name == "Lebensmittel" })
        XCTAssertFalse(food.isActive, "Inaktiv-Status bleibt erhalten")
        XCTAssertEqual(try XCTUnwrap(targetCategories.first { $0.name == "Gehalt" }).kind, .income)
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 4).first?.description, "Edeka")
    }

    func testSecondImportSkipsDuplicates() throws {
        try addSourceBooking()
        let first = try manager.importDatabase(from: sourceURL)
        XCTAssertEqual(first.bookingsImported, 1)

        let second = try manager.importDatabase(from: sourceURL)
        XCTAssertEqual(second.bookingsImported, 0)
        XCTAssertEqual(second.bookingsSkipped, 1)
        XCTAssertEqual(try ledger.bookings(year: 2026).count, 1)
    }

    /// Bewusste Entscheidung: Der Import übernimmt alle Kategorien der Quelle. Eine zuvor
    /// gelöschte Kategorie kehrt deshalb zurück, wenn eine Datei sie enthält – und die
    /// umgebuchte Buchung wird dabei zusätzlich als neue Zeile importiert (Dubletten-Erkennung
    /// sieht die andere Kategorie). Wer das nicht will, importiert keine Dateien mit solchen Kategorien.
    func testReimportRecreatesDeletedCategory() throws {
        let hobbys = try XCTUnwrap(sourceLedger.ensureCategory(name: "Hobbys", kind: .expense))
        try sourceLedger.save(BookingDraft(date: CalendarDate(iso: "2026-03-05")!, amountCents: 4200, kind: .expense,
                                           categoryID: hobbys.id, description: "Kurse"))
        _ = try manager.importDatabase(from: sourceURL)

        // Im Ziel gelöscht, Buchungen hängen an einer anderen Kategorie.
        let targetHobbys = try XCTUnwrap(ledger.categories(kind: .expense).first { $0.name == "Hobbys" })
        let other = try ledger.addCategory(name: "Sonstiges", kind: .expense)
        try ledger.deleteCategory(id: targetHobbys.id, reassignTo: other.id)

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.categoriesAdded, 1, "„Hobbys“ kommt aus der Quelle zurück")
        XCTAssertEqual(report.bookingsImported, 1, "Die Buchung darunter hängt jetzt an „Hobbys“ (die umgebuchte Kopie bleibt)")
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 3).count, 2)
    }

    func testIdenticalExistingBookingIsSkipped() throws {
        let food = try sourceLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try sourceLedger.save(BookingDraft(date: CalendarDate(iso: "2026-02-10")!, amountCents: 999, kind: .expense,
                                           categoryID: food.id, description: "Pfand"))
        // Dieselbe Buchung liegt im Ziel schon (anderer Weg, gleiche Daten).
        let targetFood = try ledger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try ledger.save(BookingDraft(date: CalendarDate(iso: "2026-02-10")!, amountCents: 999, kind: .expense,
                                     categoryID: targetFood.id, description: "Pfand"))

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.bookingsImported, 0)
        XCTAssertEqual(report.bookingsSkipped, 1)
    }

    /// Währung und Kurs gehören zur Buchung und zur Dubletten-Erkennung.
    func testForeignCurrencyBookingIsImportedWithRate() throws {
        let food = try sourceLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try sourceLedger.save(BookingDraft(date: CalendarDate(iso: "2026-02-10")!, amountCents: 8500, kind: .expense,
                                           categoryID: food.id, description: "Amazon",
                                           currency: Currency(code: "USD"), rate: ExchangeRate(ppm: 923_456)))

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.bookingsImported, 1)
        let booking = try XCTUnwrap(ledger.bookings(year: 2026, month: 2).first)
        XCTAssertEqual(booking.currency.code, "USD")
        XCTAssertEqual(booking.rate.ppm, 923_456)
        XCTAssertEqual(booking.euroCents, 7849)
        XCTAssertEqual(try ledger.totals(year: 2026, month: 2).expense, 7849, "Statistik rechnet in Euro")
    }

    /// Gleicher Betrag am gleichen Tag, andere Währung: keine Dublette.
    func testDifferentCurrencyIsNotADuplicate() throws {
        let food = try sourceLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try sourceLedger.save(BookingDraft(date: CalendarDate(iso: "2026-02-10")!, amountCents: 999, kind: .expense,
                                           categoryID: food.id, description: "Museum",
                                           currency: Currency(code: "CHF"), rate: ExchangeRate(ppm: 950_000)))
        let targetFood = try ledger.ensureCategory(name: "Lebensmittel", kind: .expense)
        try ledger.save(BookingDraft(date: CalendarDate(iso: "2026-02-10")!, amountCents: 999, kind: .expense,
                                     categoryID: targetFood.id, description: "Museum"))   // EUR, gleicher Betrag

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.bookingsImported, 1)
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 2).count, 2)
    }

    func testTrashedBookingsStayTrashed() throws {
        let id = try addSourceBooking()
        try sourceLedger.moveToTrash(id: id)

        _ = try manager.importDatabase(from: sourceURL)

        let trashed = try ledger.trashedBookings()
        XCTAssertEqual(trashed.count, 1)
        XCTAssertEqual(trashed.first?.amountCents, 1000)
        XCTAssertEqual(try ledger.bookings(year: 2026).count, 0)
    }

    func testRulesAndBudgetsAreMerged() throws {
        let hobbys = try XCTUnwrap(sourceLedger.ensureCategory(name: "Hobbys", kind: .expense))
        try sourceManager.rules.addRule(keyword: "klettern", categoryID: hobbys.id)
        var hobbysMonths = Array(repeating: 0, count: 12)
        hobbysMonths[2] = 10000
        try sourceManager.budgets.saveBudgets(year: 2026, monthlyCentsByCategory: [hobbys.id: hobbysMonths])

        // Ziel hat für „Lebensmittel“ bereits ein eigenes Budget im selben Monat – das bleibt.
        let food = try sourceLedger.ensureCategory(name: "Lebensmittel", kind: .expense)
        var foodMonths = Array(repeating: 0, count: 12)
        foodMonths[2] = 50000
        try sourceManager.budgets.saveBudgets(year: 2026, monthlyCentsByCategory: [food.id: foodMonths])
        let targetFood = try ledger.ensureCategory(name: "Lebensmittel", kind: .expense)
        var targetMonths = Array(repeating: 0, count: 12)
        targetMonths[2] = 30000
        try budgets.setBudget(categoryID: targetFood.id, year: 2026, monthlyCents: targetMonths)

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.rulesAdded, 1)
        // Es kommen nur die Monatszeilen dazu, die im Ziel noch fehlen (leere 0-Budgets sind langweilig).
        XCTAssertGreaterThanOrEqual(report.budgetsAdded, 1)
        let targetHobbys = try XCTUnwrap(ledger.categories(kind: .expense).first { $0.name == "Hobbys" })
        let entries = try manager.budgets.budgets(year: 2026)
        XCTAssertEqual(try XCTUnwrap(entries.first { $0.categoryID == targetHobbys.id && $0.month == 3 }).cents, 10000)
        XCTAssertEqual(try XCTUnwrap(entries.first { $0.categoryID == targetFood.id && $0.month == 3 }).cents, 30000)
        let rules = try manager.rules.rules(kind: .expense)
        XCTAssertTrue(rules.contains { $0.keyword == "klettern" })
    }

    // MARK: Altversionen

    func testLegacyDatabaseIsUpgradedDuringImport() throws {
        // Datenbank im alten Schema (Version 1/2), wie sie eine frühere App-Version hinterlässt.
        let legacyURL = directory.appendingPathComponent("legacy.sqlite")
        let db = try SQLiteDatabase(path: legacyURL.path)
        try db.exec(Migrations.v1)
        try db.exec(Migrations.v2)
        // Alte Datenbanken bringen ihre eigenen Kategorien mit – hier explizit angelegt.
        try db.run("INSERT INTO categories(name, type) VALUES('Lebensmittel', 'expense')")
        let categoryID = db.lastInsertRowID
        try db.run("""
            INSERT INTO transactions(date, amount_cents, type, category_id, description, created_at, updated_at)
            VALUES('2025-06-15', 2300, 'expense', ?, 'alte Buchung', '2025-06-15T10:00:00Z', '2025-06-15T10:00:00Z')
            """, [categoryID])

        let report = try manager.importDatabase(from: legacyURL)

        XCTAssertEqual(report.bookingsImported, 1)
        let booking = try XCTUnwrap(ledger.bookings(year: 2025, month: 6).first)
        XCTAssertEqual(booking.description, "alte Buchung")
        XCTAssertEqual(booking.person, "")   // Spalte „person“ kam später (Migration 5)

        // Das Original bleibt unverändert: es wurde nie migriert.
        let columns = try db.query("PRAGMA table_info(transactions)") { $0.text(1) }
        XCTAssertFalse(columns.contains("person"))
    }

    // MARK: Ablehnung

    func testRejectsFileThatIsNotADatabase() throws {
        let junk = directory.appendingPathComponent("junk.sqlite")
        try Data("Das ist keine Datenbank.".utf8).write(to: junk)

        XCTAssertThrowsError(try manager.importDatabase(from: junk)) { error in
            guard case LedgerError.invalid = error else { return XCTFail("Falscher Fehlertyp: \(error)") }
        }
        XCTAssertEqual(try ledger.bookings(year: 2026).count, 0)   // Ziel unverändert
    }

    func testRefusesToImportTheCurrentDatabase() throws {
        XCTAssertThrowsError(try manager.importDatabase(from: databaseURL))
    }

    // MARK: Sicherheit

    func testSourceFileStaysUnchangedAndBackupIsCreated() throws {
        try addSourceBooking()
        sourceManager = nil   // Verbindung schließen, damit alles in der Datei liegt
        let before = try Data(contentsOf: sourceURL)

        let report = try manager.importDatabase(from: sourceURL)

        XCTAssertEqual(report.bookingsImported, 1)
        XCTAssertEqual(before, try Data(contentsOf: sourceURL))   // Original bitgleich
        let backups = try FileManager.default.contentsOfDirectory(atPath: manager.backupDirectory.path)
        XCTAssertTrue(backups.contains { $0.hasPrefix("vor-import-") })
    }
}