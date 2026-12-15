import XCTest
import HBCore
@testable import HBStore

/// Jeder Test bekommt einen frischen Ordner mit leerer Datenbank.
class StoreTestCase: XCTestCase {
    var directory: URL!
    var manager: DatabaseManager!
    var ledger: LedgerService!
    var budgets: BudgetService!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try openManager()
    }

    override func tearDownWithError() throws {
        manager = nil
        ledger = nil
        budgets = nil
        try? FileManager.default.removeItem(at: directory)
    }

    var databaseURL: URL { directory.appendingPathComponent("test.sqlite") }

    func openManager() throws {
        manager = try DatabaseManager(databaseURL: databaseURL)
        ledger = LedgerService(repository: manager.ledger, rules: manager.rules)
        budgets = BudgetService(budgets: manager.budgets, ledger: manager.ledger)
    }

    func category(_ name: String, _ kind: Kind) throws -> BookingCategory {
        try XCTUnwrap(ledger.categories(kind: kind).first { $0.name == name })
    }

    @discardableResult
    func add(_ iso: String, _ cents: Int, _ kind: Kind, _ category: BookingCategory, _ text: String = "",
             person: String = "", currency: Currency = .eur, rate: ExchangeRate? = nil) throws -> Int64 {
        try ledger.save(BookingDraft(date: CalendarDate(iso: iso)!, amountCents: cents, kind: kind,
                                     categoryID: category.id, description: text, person: person,
                                     currency: currency, rate: rate))
    }
}
