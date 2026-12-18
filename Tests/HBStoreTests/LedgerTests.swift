import XCTest
import HBCore
@testable import HBStore

final class LedgerTests: StoreTestCase {
    /// Eine neue Datenbank startet leer: keine Standardkategorien, keine Standardregeln.
    /// Kategorien kommen vom Nutzer oder aus dem Import einer bestehenden Datei.
    func testFreshDatabaseStartsEmpty() throws {
        XCTAssertEqual(try ledger.categories(includeInactive: true).count, 0)
        XCTAssertEqual(try ledger.rules().count, 0)
    }

    func testMonthAndYearTotals() throws {
        let salary = try category("Gehalt", .income), food = try category("Lebensmittel", .expense)
        try add("2026-12-01", 300_000, .income, salary)
        try add("2026-12-02", 4250, .expense, food)
        try add("2026-11-30", 1000, .expense, food)
        let month = try ledger.totals(year: 2026, month: 12)
        XCTAssertEqual(month, Totals(income: 300_000, expense: 4250))
        XCTAssertEqual(month.balance, 295_750)
        XCTAssertEqual(try ledger.totals(year: 2026).expense, 5250)
        XCTAssertEqual(try ledger.totals(year: 2025).balance, 0)
    }

    func testMonthBoundaries() throws {
        let food = try category("Lebensmittel", .expense)
        for (day, cents) in [("2026-01-31", 100), ("2026-02-01", 200), ("2026-12-31", 400), ("2027-01-01", 800)] {
            try add(day, cents, .expense, food)
        }
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 1).map(\.amountCents), [100])
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 12).map(\.amountCents), [400])
        XCTAssertEqual(try ledger.totals(year: 2026).expense, 700)
    }

    func testListIsNewestFirstAndFilterByKind() throws {
        let food = try category("Lebensmittel", .expense), salary = try category("Gehalt", .income)
        try add("2026-03-01", 100, .expense, food)
        try add("2026-03-05", 200, .expense, food)
        try add("2026-03-03", 5000, .income, salary)
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 3).map { $0.date.day }, [5, 3, 1])
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 3, kind: .income).count, 1)
    }

    func testValidation() throws {
        let food = try category("Lebensmittel", .expense), salary = try category("Gehalt", .income)
        XCTAssertThrowsError(try add("2026-12-01", 100, .expense, salary))   // Kategorie passt nicht zur Art
        XCTAssertThrowsError(try add("2026-12-01", 0, .expense, food))
        XCTAssertThrowsError(try add("2026-12-01", -5, .expense, food))
        XCTAssertThrowsError(try ledger.totals(month: 3))                    // Monat ohne Jahr
    }

    func testEditAndTrash() throws {
        let food = try category("Lebensmittel", .expense)
        let id = try add("2026-12-01", 100, .expense, food, "alt")
        try ledger.save(BookingDraft(id: id, date: CalendarDate(iso: "2026-12-02")!, amountCents: 250,
                                     kind: .expense, categoryID: food.id, description: " neu ", person: " Anna "))
        let booking = try XCTUnwrap(try ledger.bookings().first)
        XCTAssertEqual(booking.amountCents, 250)
        XCTAssertEqual(booking.description, "neu")
        XCTAssertEqual(booking.person, "Anna")
        XCTAssertEqual(booking.date.iso, "2026-12-02")

        try ledger.moveToTrash(id: id)
        XCTAssertTrue(try ledger.bookings().isEmpty)
        XCTAssertEqual(try ledger.trashedBookings().count, 1)
        XCTAssertEqual(try ledger.totals(year: 2026).expense, 0, "Papierkorb zählt nicht in Statistiken")
        try ledger.restoreFromTrash(id: id)
        XCTAssertEqual(try ledger.totals(year: 2026).expense, 250)
    }

    func testPersonIsOptionalAndFeedsSuggestions() throws {
        let food = try category("Lebensmittel", .expense)
        // Ohne „Wer?“ bleibt das Feld leer.
        let anonymous = try add("2026-12-01", 100, .expense, food, "REWE")
        XCTAssertEqual(try ledger.bookings().first { $0.id == anonymous }?.person, "")

        // Vorschläge: geleert und abgeschnitten, häufigste zuerst, Papierkorb zählt nicht mit.
        try add("2026-12-02", 200, .expense, food, "REWE", person: " Anna ")
        try add("2026-12-03", 300, .expense, food, "Tanken", person: "Anna")
        let ben = try add("2026-12-04", 400, .expense, food, "Miete", person: "Ben")
        XCTAssertEqual(try ledger.bookings().first?.person, "Ben")
        XCTAssertEqual(try ledger.knownPersons(), ["Anna", "Ben"])
        try ledger.moveToTrash(id: ben)
        XCTAssertEqual(try ledger.knownPersons(), ["Anna"], "Papierkorb und Leere schlagen keine Vorschläge vor")
    }

    func testArchivedCategoryKeepsHistoryAndCanBeKeptWhenEditing() throws {
        let food = try category("Lebensmittel", .expense)
        let id = try add("2026-12-01", 100, .expense, food)
        try ledger.setCategoryActive(id: food.id, isActive: false)
        XCTAssertFalse(try ledger.categories(kind: .expense).contains { $0.id == food.id })
        XCTAssertEqual(try ledger.bookings().first?.categoryID, food.id)
        // Bearbeiten mit der alten Kategorie bleibt erlaubt …
        try ledger.save(BookingDraft(id: id, date: CalendarDate(iso: "2026-12-01")!, amountCents: 150, kind: .expense, categoryID: food.id))
        // … eine neue Buchung darauf nicht.
        XCTAssertThrowsError(try add("2026-12-02", 100, .expense, food))
    }

    func testAddRenameAndDuplicateCategories() throws {
        let pets = try ledger.addCategory(name: "  Haustier ", kind: .expense)
        XCTAssertEqual(pets.name, "Haustier")
        XCTAssertThrowsError(try ledger.addCategory(name: "haustier", kind: .expense))
        XCTAssertThrowsError(try ledger.addCategory(name: "   ", kind: .expense))
        try ledger.renameCategory(id: pets.id, name: "Tiere")
        _ = try ledger.addCategory(name: "Andere", kind: .expense)
        XCTAssertThrowsError(try ledger.renameCategory(id: pets.id, name: "andere"))   // kollidiert mit „Andere“ (Groß-/Kleinschreibung egal)
        let again = try ledger.addCategory(name: "Haustier", kind: .expense)   // Name ist wieder frei
        XCTAssertNotEqual(again.id, pets.id)
    }

    func testAddingAnArchivedCategoryReactivatesIt() throws {
        let food = try category("Lebensmittel", .expense)
        try ledger.setCategoryActive(id: food.id, isActive: false)
        let again = try ledger.addCategory(name: "Lebensmittel", kind: .expense)
        XCTAssertEqual(again.id, food.id)
        XCTAssertTrue(try ledger.categories(kind: .expense).contains { $0.id == food.id })
    }

    func testYearlyReport() throws {
        let salary = try category("Gehalt", .income), food = try category("Lebensmittel", .expense)
        try add("2026-01-05", 250_000, .income, salary)
        try add("2026-02-10", 1234, .expense, food)
        try add("2026-02-11", 66, .expense, food)
        try add("2025-02-10", 9999, .expense, food)
        let report = try ledger.yearlyReport(year: 2026)
        XCTAssertEqual(report.rows.map(\.name), ["Gehalt", "Lebensmittel"])   // Einnahmen zuerst
        XCTAssertEqual(report.rows[0].months[0], 250_000)
        XCTAssertEqual(report.rows[1].months[1], 1300)
        XCTAssertEqual(report.rows[1].total, 1300)
        XCTAssertEqual(report.balanceByMonth[0], 250_000)
        XCTAssertEqual(report.balanceByMonth[1], -1300)
        XCTAssertEqual(report.totals.balance, 248_700)
        XCTAssertTrue(try ledger.yearlyReport(year: 2024).rows.isEmpty)
    }

    func testYearsIncludeCurrentYear() throws {
        let food = try category("Lebensmittel", .expense)
        try add("2020-05-01", 100, .expense, food)
        let years = try ledger.years()
        XCTAssertTrue(years.contains(2020))
        XCTAssertTrue(years.contains(CalendarDate.today.year))
        XCTAssertEqual(years, years.sorted(by: >))
    }

    func testRulesSuggestCategories() throws {
        let food = try category("Lebensmittel", .expense)
        try ledger.addRule(keyword: "rewe", categoryID: food.id)   // Regeln pflegt der Nutzer selbst
        XCTAssertEqual(try ledger.suggestCategory(description: "REWE Markt", kind: .expense), food.id)
        XCTAssertNil(try ledger.suggestCategory(description: "REWE", kind: .income))
        let pets = try ledger.addCategory(name: "Haustier", kind: .expense)
        try ledger.addRule(keyword: "  Fressnapf ", categoryID: pets.id)
        try ledger.addRule(keyword: "fressnapf", categoryID: pets.id)   // Duplikat wird ignoriert
        XCTAssertEqual(try ledger.rules(kind: .expense).filter { $0.categoryID == pets.id }.count, 1)
        XCTAssertEqual(try ledger.suggestCategory(description: "Fressnapf Berlin", kind: .expense), pets.id)
        let rule = try XCTUnwrap(try ledger.rules(kind: .expense).first { $0.categoryID == pets.id })
        try ledger.deleteRule(id: rule.id)
        XCTAssertNil(try ledger.suggestCategory(description: "Fressnapf", kind: .expense))
        XCTAssertThrowsError(try ledger.addRule(keyword: "", categoryID: pets.id))
    }
}
