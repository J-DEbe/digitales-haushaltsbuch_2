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
        let salary = try category("Gehalt"), food = try category("Lebensmittel")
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
        let food = try category("Lebensmittel")
        for (day, cents) in [("2026-01-31", 100), ("2026-02-01", 200), ("2026-12-31", 400), ("2027-01-01", 800)] {
            try add(day, cents, .expense, food)
        }
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 1).map(\.amountCents), [100])
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 12).map(\.amountCents), [400])
        XCTAssertEqual(try ledger.totals(year: 2026).expense, 700)
    }

    func testListIsNewestFirstAndFilterByKind() throws {
        let food = try category("Lebensmittel"), salary = try category("Gehalt")
        try add("2026-03-01", 100, .expense, food)
        try add("2026-03-05", 200, .expense, food)
        try add("2026-03-03", 5000, .income, salary)
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 3).map { $0.date.day }, [5, 3, 1])
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 3, kind: .income).count, 1)
    }

    func testFilterByCategoryAndTotalsFollowTheFilter() throws {
        let food = try category("Lebensmittel"), rent = try category("Miete")
        let salary = try category("Gehalt")
        try add("2026-03-01", 100, .expense, food)
        try add("2026-03-02", 250, .expense, food)
        try add("2026-03-03", 900, .expense, rent)
        try add("2026-03-04", 5000, .income, salary)
        // Nur eine Kategorie (neueste zuerst) …
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 3, categoryID: food.id).map(\.amountCents), [250, 100])
        // … Art und Kategorie kombiniert:
        XCTAssertEqual(try ledger.bookings(year: 2026, month: 3, kind: .expense, categoryID: food.id).count, 2)
        XCTAssertTrue(try ledger.bookings(year: 2026, month: 3, kind: .income, categoryID: food.id).isEmpty)
        // Die Summen folgen denselben Filtern:
        XCTAssertEqual(try ledger.totals(year: 2026, month: 3, categoryID: food.id), Totals(income: 0, expense: 350))
        XCTAssertEqual(try ledger.totals(year: 2026, month: 3, kind: .income), Totals(income: 5000, expense: 0))
        // Ohne Filter wie bisher alles:
        XCTAssertEqual(try ledger.totals(year: 2026, month: 3), Totals(income: 5000, expense: 1250))
    }

    func testValidation() throws {
        let food = try category("Lebensmittel")
        XCTAssertThrowsError(try add("2026-12-01", 0, .expense, food))
        XCTAssertThrowsError(try add("2026-12-01", -5, .expense, food))
        XCTAssertThrowsError(try ledger.totals(month: 3))                    // Monat ohne Jahr
    }

    /// Eine Kategorie kann Einnahmen und Ausgaben enthalten (Art gehört zur Buchung).
    func testCategoryCanHoldIncomeAndExpense() throws {
        let shared = try category("Nebenkosten")
        try add("2026-01-01", 1000, .expense, shared)
        try add("2026-01-02", 400, .income, shared)
        let used = try ledger.usedKindsByCategory()
        XCTAssertEqual(used[shared.id], [.income, .expense])
        XCTAssertEqual(try ledger.totals(year: 2026, month: 1, categoryID: shared.id), Totals(income: 400, expense: 1000))
        let report = try ledger.yearlyReport(year: 2026)
        XCTAssertEqual(report.rows.map(\.name), ["Nebenkosten"])
        XCTAssertEqual(report.rows[0].months[0], -600, "Jahresbericht zeigt den Netto-Wert")
        XCTAssertEqual(report.rows[0].incomeMonths[0], 400)
        XCTAssertEqual(report.rows[0].expenseMonths[0], 1000)
        XCTAssertEqual(report.totals, Totals(income: 400, expense: 1000))
    }

    func testEditAndTrash() throws {
        let food = try category("Lebensmittel")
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
        let food = try category("Lebensmittel")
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
        let food = try category("Lebensmittel")
        let id = try add("2026-12-01", 100, .expense, food)
        try ledger.setCategoryActive(id: food.id, isActive: false)
        XCTAssertFalse(try ledger.categories().contains { $0.id == food.id })
        XCTAssertEqual(try ledger.bookings().first?.categoryID, food.id)
        // Bearbeiten mit der alten Kategorie bleibt erlaubt …
        try ledger.save(BookingDraft(id: id, date: CalendarDate(iso: "2026-12-01")!, amountCents: 150, kind: .expense, categoryID: food.id))
        // … eine neue Buchung darauf nicht.
        XCTAssertThrowsError(try add("2026-12-02", 100, .expense, food))
    }

    func testAddRenameAndDuplicateCategories() throws {
        let pets = try ledger.addCategory(name: "  Haustier ")
        XCTAssertEqual(pets.name, "Haustier")
        XCTAssertThrowsError(try ledger.addCategory(name: "haustier"))
        XCTAssertThrowsError(try ledger.addCategory(name: "   "))
        try ledger.renameCategory(id: pets.id, name: "Tiere")
        _ = try ledger.addCategory(name: "Andere")
        XCTAssertThrowsError(try ledger.renameCategory(id: pets.id, name: "andere"))   // kollidiert mit „Andere“ (Groß-/Kleinschreibung egal)
        let again = try ledger.addCategory(name: "Haustier")   // Name ist wieder frei
        XCTAssertNotEqual(again.id, pets.id)
    }

    func testAddingAnArchivedCategoryReactivatesIt() throws {
        let food = try category("Lebensmittel")
        try ledger.setCategoryActive(id: food.id, isActive: false)
        let again = try ledger.addCategory(name: "Lebensmittel")
        XCTAssertEqual(again.id, food.id)
        XCTAssertTrue(try ledger.categories().contains { $0.id == food.id })
    }

    func testYearlyReport() throws {
        let salary = try category("Gehalt"), food = try category("Lebensmittel")
        try add("2026-01-05", 250_000, .income, salary)
        try add("2026-02-10", 1234, .expense, food)
        try add("2026-02-11", 66, .expense, food)
        try add("2025-02-10", 9999, .expense, food)
        let report = try ledger.yearlyReport(year: 2026)
        XCTAssertEqual(report.rows.map(\.name), ["Gehalt", "Lebensmittel"])   // alphabetisch
        XCTAssertEqual(report.rows[0].months[0], 250_000)
        XCTAssertEqual(report.rows[1].months[1], -1300)
        XCTAssertEqual(report.rows[1].total, -1300)
        XCTAssertEqual(report.balanceByMonth[0], 250_000)
        XCTAssertEqual(report.balanceByMonth[1], -1300)
        XCTAssertEqual(report.totals.balance, 248_700)
        XCTAssertTrue(try ledger.yearlyReport(year: 2024).rows.isEmpty)
    }

    func testYearsIncludeCurrentYear() throws {
        let food = try category("Lebensmittel")
        try add("2020-05-01", 100, .expense, food)
        let years = try ledger.years()
        XCTAssertTrue(years.contains(2020))
        XCTAssertTrue(years.contains(CalendarDate.today.year))
        XCTAssertEqual(years, years.sorted(by: >))
    }

    func testRulesSuggestCategories() throws {
        let food = try category("Lebensmittel")
        try ledger.addRule(keyword: "rewe", categoryID: food.id)   // Regeln pflegt der Nutzer selbst
        XCTAssertEqual(try ledger.suggestCategory(description: "REWE Markt"), food.id)
        XCTAssertEqual(try ledger.suggestCategory(description: "REWE"), food.id, "Regeln sind art-neutral")
        let pets = try ledger.addCategory(name: "Haustier")
        try ledger.addRule(keyword: "  Fressnapf ", categoryID: pets.id)
        try ledger.addRule(keyword: "fressnapf", categoryID: pets.id)   // Duplikat wird ignoriert
        XCTAssertEqual(try ledger.rules().filter { $0.categoryID == pets.id }.count, 1)
        XCTAssertEqual(try ledger.suggestCategory(description: "Fressnapf Berlin"), pets.id)
        let rule = try XCTUnwrap(try ledger.rules().first { $0.categoryID == pets.id })
        try ledger.deleteRule(id: rule.id)
        XCTAssertNil(try ledger.suggestCategory(description: "Fressnapf"))
        XCTAssertThrowsError(try ledger.addRule(keyword: "", categoryID: pets.id))
    }

    // MARK: Löschen einer Kategorie

    func testDeleteUnusedCategoryRemovesItsRules() throws {
        let food = try category("Lebensmittel")
        try ledger.addRule(keyword: "rewe", categoryID: food.id)
        try ledger.deleteCategory(id: food.id)
        XCTAssertTrue(try ledger.categories(includeInactive: true).isEmpty)
        XCTAssertTrue(try ledger.rules().isEmpty, "Stichwort-Regeln verschwinden mit der Kategorie")
    }

    func testDeleteInUseCategoryNeedsTarget() throws {
        let food = try category("Lebensmittel")
        try add("2026-12-01", 100, .expense, food)
        // Ohne Zielkategorie schützt die Datenbank die Kategorie mit Buchungen.
        XCTAssertThrowsError(try ledger.deleteCategory(id: food.id)) { error in
            guard case LedgerError.database(let message) = error else { return XCTFail("Falscher Fehlertyp: \(error)") }
            XCTAssertEqual(message, "Kategorie wird noch verwendet")
        }
        XCTAssertEqual(try ledger.categories().count, 1, "Die Kategorie bleibt unangetastet")
    }

    func testDeleteInUseCategoryMovesBookingsToTarget() throws {
        let food = try category("Lebensmittel")
        let pets = try category("Haustier")
        try ledger.addRule(keyword: "rewe", categoryID: food.id)
        try add("2026-12-01", 100, .expense, food, "Futter")
        let trashedID = try add("2026-12-02", 200, .expense, food, "Alt")
        try ledger.moveToTrash(id: trashedID)

        try ledger.deleteCategory(id: food.id, reassignTo: pets.id)

        XCTAssertEqual(try ledger.bookings().first?.categoryID, pets.id)
        XCTAssertEqual(try ledger.bookings().first?.amountCents, 100)
        XCTAssertEqual(try ledger.trashedBookings().first?.categoryID, pets.id, "Auch der Papierkorb hängt neu ein")
        XCTAssertFalse(try ledger.categories(includeInactive: true).contains { $0.id == food.id })
        XCTAssertTrue(try ledger.rules().isEmpty, "Die Stichwort-Regeln der gelöschten Kategorie sind weg")
    }

    func testDeleteCategoryMergesBudgetsWithTarget() throws {
        let food = try category("Lebensmittel")
        let pets = try category("Haustier")
        var foodMonths = Array(repeating: 0, count: 12)
        foodMonths[2] = 10_000   // März
        foodMonths[3] = 700      // April
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: foodMonths)
        var petsMonths = Array(repeating: 0, count: 12)
        petsMonths[2] = 5_000    // März – wird addiert
        petsMonths[4] = 100      // Mai – bleibt unverändert
        try budgets.setBudget(categoryID: pets.id, year: 2026, monthlyCents: petsMonths)

        // Budgets allein blockieren das Löschen …
        XCTAssertThrowsError(try ledger.deleteCategory(id: food.id))
        // … mit Zielkategorie werden die Monatsbudgets addiert und die Kategorie ist weg.
        try ledger.deleteCategory(id: food.id, reassignTo: pets.id)

        let merged = try budgets.monthlyBudget(categoryID: pets.id, year: 2026)
        XCTAssertEqual(merged[2], 15_000)
        XCTAssertEqual(merged[3], 700)
        XCTAssertEqual(merged[4], 100)
    }

    func testDeleteCategoryRejectsInvalidTargets() throws {
        let food = try category("Lebensmittel")
        _ = try category("Gehalt")
        XCTAssertThrowsError(try ledger.deleteCategory(id: food.id, reassignTo: food.id))       // nicht auf sich selbst
        XCTAssertThrowsError(try ledger.deleteCategory(id: food.id, reassignTo: 999_999))       // Ziel existiert nicht
        XCTAssertThrowsError(try ledger.deleteCategory(id: 999_999))                            // Kategorie existiert nicht
        XCTAssertEqual(try ledger.categories().count, 2)
    }

    func testDeleteCategoryMovesBookingsToCategoryOfOtherKind() throws {
        // Jede Kategorie ist ein gültiges Ziel – auch wenn Buchungen ihre Art wechseln.
        let food = try category("Lebensmittel")
        let salary = try category("Gehalt")
        try add("2026-12-01", 100, .expense, food)
        try ledger.deleteCategory(id: food.id, reassignTo: salary.id)
        XCTAssertEqual(try ledger.bookings().first?.categoryID, salary.id)
        XCTAssertEqual(try ledger.bookings().first?.kind, .expense)
    }

    func testDeleteInactiveCategoryInUseWithTarget() throws {
        let food = try category("Lebensmittel")
        try add("2026-12-01", 100, .expense, food)
        try ledger.setCategoryActive(id: food.id, isActive: false)
        let pets = try category("Haustier")
        try ledger.deleteCategory(id: food.id, reassignTo: pets.id)
        XCTAssertEqual(try ledger.bookings().first?.categoryID, pets.id)
    }
}
