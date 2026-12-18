import XCTest
import HBCore
@testable import HBStore

final class BudgetTests: StoreTestCase {
    func testSetAndReadBudgetWithRollover() throws {
        let food = try category("Lebensmittel", .expense)
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-10", 4000, .expense, food)
        try add("2026-02-10", 15_000, .expense, food)

        let plan = try budgets.plan(year: 2026)
        let line = try XCTUnwrap(plan.lines.first { $0.category.id == food.id })
        XCTAssertEqual(line.yearBudget, 120_000)
        XCTAssertEqual(line.months[0].remaining, 6000)
        XCTAssertEqual(line.months[1].available, 16_000)
        XCTAssertEqual(line.months[1].remaining, 1000)
        XCTAssertEqual(plan.total(month: 2).spent, 15_000)
    }

    func testNoCarryOverIntoANewYear() throws {
        let food = try category("Lebensmittel", .expense)
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.setBudget(categoryID: food.id, year: 2027, monthlyCents: Array(repeating: 10_000, count: 12))
        let january = try XCTUnwrap(try budgets.plan(year: 2027).lines.first { $0.category.id == food.id }).months[0]
        XCTAssertEqual(january.carryIn, 0)
        XCTAssertEqual(january.available, 10_000)
    }

    func testTrashedBookingsDoNotCountAsSpent() throws {
        let food = try category("Lebensmittel", .expense)
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        let id = try add("2026-03-01", 5000, .expense, food)
        try ledger.moveToTrash(id: id)
        let line = try XCTUnwrap(try budgets.plan(year: 2026).lines.first { $0.category.id == food.id })
        XCTAssertEqual(line.months[2].spent, 0)
    }

    func testValidation() throws {
        let food = try category("Lebensmittel", .expense), salary = try category("Gehalt", .income)
        XCTAssertThrowsError(try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: [1, 2, 3]))
        XCTAssertThrowsError(try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: -1, count: 12)))
        XCTAssertThrowsError(try budgets.setBudget(categoryID: salary.id, year: 2026, monthlyCents: Array(repeating: 1, count: 12)))
    }

    func testCopyFromPreviousYear() throws {
        let food = try category("Lebensmittel", .expense)
        XCTAssertThrowsError(try budgets.copyBudgets(from: 2026, to: 2027))   // nichts zu kopieren
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: BudgetService.split(yearlyCents: 100_000))
        XCTAssertEqual(try budgets.copyBudgets(from: 2026, to: 2027), 1)
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2027).reduce(0, +), 100_000)
    }

    func testUnbudgetedSpendingIsReportedSeparately() throws {
        let food = try category("Lebensmittel", .expense)
        try add("2026-04-01", 2500, .expense, food)
        let plan = try budgets.plan(year: 2026)
        XCTAssertNil(plan.lines.first { $0.category.id == food.id })   // kein Budget → nicht im Plan
        let line = try XCTUnwrap(plan.unbudgeted.first { $0.category.id == food.id })
        XCTAssertFalse(line.hasBudget)
        XCTAssertEqual(line.months[3].status, .over)
    }

    func testPlanShowsOnlyBudgetedCategories() throws {
        let food = try category("Lebensmittel", .expense)
        _ = try category("Miete", .expense)   // aktiv, aber nie budgetiert → nicht sichtbar
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        let plan = try budgets.plan(year: 2026)
        XCTAssertEqual(plan.lines.map(\.category.id), [food.id])
    }

    func testBudgetOfInactiveCategoryStaysVisible() throws {
        // Jahres-Historie: Eine deaktivierte Kategorie zeigt ihr Budget ihres Jahres weiterhin.
        let food = try category("Lebensmittel", .expense)
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try ledger.setCategoryActive(id: food.id, isActive: false)
        let plan = try budgets.plan(year: 2026)
        XCTAssertNotNil(plan.lines.first { $0.category.id == food.id })
    }

    func testAddBudgetsSeedsFromPreviousYear() throws {
        let food = try category("Lebensmittel", .expense)
        let car = try category("Auto", .expense)
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: BudgetService.split(yearlyCents: 120_000))
        let added = try budgets.addBudgets(categoryIDs: [food.id, car.id], year: 2027, seedFromYear: 2026)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2027), Array(repeating: 10_000, count: 12))
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: car.id, year: 2027), Array(repeating: 0, count: 12))
        // Schon budgetierte Kategorien werden übersprungen (idempotent), ihre Werte bleiben.
        let again = try budgets.addBudgets(categoryIDs: [food.id, car.id], year: 2027, seedFromYear: 2026)
        XCTAssertEqual(again, 0)
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2027), Array(repeating: 10_000, count: 12))
    }

    func testAddBudgetsWithoutSeedStartsAtZero() throws {
        let food = try category("Lebensmittel", .expense)
        XCTAssertEqual(try budgets.addBudgets(categoryIDs: [food.id], year: 2027), 1)
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2027), Array(repeating: 0, count: 12))
    }

    func testAddBudgetsRejectsIncomeCategory() throws {
        let salary = try category("Gehalt", .income)
        XCTAssertThrowsError(try budgets.addBudgets(categoryIDs: [salary.id], year: 2026))
    }

    func testRemoveBudgetOnlyAffectsOneYear() throws {
        let food = try category("Lebensmittel", .expense)
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.setBudget(categoryID: food.id, year: 2027, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.removeBudget(categoryID: food.id, year: 2026)
        XCTAssertTrue(try budgets.plan(year: 2026).lines.isEmpty)
        XCTAssertEqual(try budgets.plan(year: 2027).lines.count, 1)
    }

    func testRemoveBudgetRejectsIncomeCategory() throws {
        let salary = try category("Gehalt", .income)
        XCTAssertThrowsError(try budgets.removeBudget(categoryID: salary.id, year: 2026))
    }

    func testBudgetYearsIncludeBudgetYearsAndCurrentYear() throws {
        let food = try category("Lebensmittel", .expense)
        try budgets.setBudget(categoryID: food.id, year: 2019, monthlyCents: Array(repeating: 10_000, count: 12))
        let years = try budgets.budgetYears()
        XCTAssertEqual(years.first, max(CalendarDate.today.year + 1, 2019))   // neueste zuerst
        XCTAssertTrue(years.contains(CalendarDate.today.year))
        XCTAssertTrue(years.contains(2019))
        XCTAssertEqual(Set(years).count, years.count)                        // keine Duplikate
    }

    func testBudgetYearsIncludeBookingYears() throws {
        // Jahre mit Buchungen sind erreichbar – auch ohne Budgets (Nachtragen historischer Budgets).
        let food = try category("Lebensmittel", .expense)
        try add("2022-05-01", 500, .expense, food)
        XCTAssertTrue(try budgets.budgetYears().contains(2022))
        XCTAssertTrue(try budgets.plan(year: 2022).lines.isEmpty)            // aber noch ohne Budget
    }

    func testWriteRejectsOutOfRangeYears() throws {
        let food = try category("Lebensmittel", .expense)
        let months = Array(repeating: 10_000, count: 12)
        XCTAssertThrowsError(try budgets.setBudget(categoryID: food.id, year: BudgetService.minYear - 1, monthlyCents: months))
        XCTAssertThrowsError(try budgets.setBudget(categoryID: food.id, year: BudgetService.maxYear + 1, monthlyCents: months))
        XCTAssertThrowsError(try budgets.addBudgets(categoryIDs: [food.id], year: BudgetService.minYear - 1))
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: months)
        XCTAssertThrowsError(try budgets.copyBudgets(from: 2026, to: BudgetService.maxYear + 1))
    }

    func testHistoricalBudgetCanBeCreatedManually() throws {
        // Der Kernanwendungsfall: Budget für ein früheres Jahr nachtragen – Jahr ohne Buchungen
        // und ohne Budgets; Kategorien hinzufügen + Beträge schreiben muss funktionieren.
        let food = try category("Lebensmittel", .expense)
        XCTAssertEqual(try budgets.addBudgets(categoryIDs: [food.id], year: 2022), 1)
        try budgets.setBudget(categoryID: food.id, year: 2022, monthlyCents: BudgetService.split(yearlyCents: 120_000))
        let line = try XCTUnwrap(try budgets.plan(year: 2022).lines.first { $0.category.id == food.id })
        XCTAssertEqual(line.yearBudget, 120_000)
        XCTAssertTrue(try budgets.budgetYears().contains(2022))
    }
}
