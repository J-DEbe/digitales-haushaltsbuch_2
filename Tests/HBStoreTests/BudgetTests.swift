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

    func testUnbudgetedSpendingStillAppears() throws {
        let food = try category("Lebensmittel", .expense)
        try add("2026-04-01", 2500, .expense, food)
        let line = try XCTUnwrap(try budgets.plan(year: 2026).lines.first { $0.category.id == food.id })
        XCTAssertFalse(line.hasBudget)
        XCTAssertEqual(line.months[3].status, .over)
    }
}
