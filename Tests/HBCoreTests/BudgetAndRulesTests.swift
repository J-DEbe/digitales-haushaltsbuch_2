import XCTest
@testable import HBCore

final class BudgetMathTests: XCTestCase {
    private func padded(_ values: [Int]) -> [Int] { values + Array(repeating: 0, count: 12 - values.count) }

    func testUnusedBudgetRollsIntoNextMonth() {
        let months = BudgetService.rollover(budget: Array(repeating: 10000, count: 12), spent: padded([4000, 15000]))
        XCTAssertEqual(months[0].remaining, 6000)
        XCTAssertEqual(months[1].carryIn, 6000)
        XCTAssertEqual(months[1].available, 16000)
        XCTAssertEqual(months[1].remaining, 1000)
        XCTAssertEqual(months[2].carryIn, 1000)
    }

    func testOverspendingReducesLaterMonthsByDefault() {
        let months = BudgetService.rollover(budget: Array(repeating: 10000, count: 12), spent: padded([13000]))
        XCTAssertEqual(months[0].remaining, -3000)
        XCTAssertEqual(months[1].carryIn, -3000)
        XCTAssertEqual(months[1].available, 7000)
    }

    func testOverspendingCanBeIgnoredForCarryOver() {
        let months = BudgetService.rollover(budget: Array(repeating: 10000, count: 12), spent: padded([13000]), carryOverspend: false)
        XCTAssertEqual(months[1].carryIn, 0)
        XCTAssertEqual(months[1].available, 10000)
    }

    func testJanuaryAlwaysStartsAtZero() {
        // Es gibt keinen Parameter für ein Vorjahr: ein Jahr wird immer isoliert gerechnet.
        let months = BudgetService.rollover(budget: Array(repeating: 5000, count: 12), spent: Array(repeating: 0, count: 12))
        XCTAssertEqual(months[0].carryIn, 0)
        XCTAssertEqual(months[11].carryIn, 55000)
        XCTAssertEqual(months[11].remaining, 60000)
    }

    func testSplitSpreadsEvenlyAndKeepsEveryCent() {
        XCTAssertEqual(BudgetService.split(yearlyCents: 120000), Array(repeating: 10000, count: 12))
        let odd = BudgetService.split(yearlyCents: 100000)
        XCTAssertEqual(odd.reduce(0, +), 100000)
        XCTAssertEqual(odd[0], 8333)
        XCTAssertEqual(odd[11], 8337)
        XCTAssertEqual(BudgetService.split(yearlyCents: 0), Array(repeating: 0, count: 12))
    }

    func testStatus() {
        XCTAssertEqual(BudgetMonth(month: 1, budget: 10000, carryIn: 0, spent: 7900).status, .ok)
        XCTAssertEqual(BudgetMonth(month: 1, budget: 10000, carryIn: 0, spent: 8000).status, .warning)
        XCTAssertEqual(BudgetMonth(month: 1, budget: 10000, carryIn: 0, spent: 10000).status, .warning)
        XCTAssertEqual(BudgetMonth(month: 1, budget: 10000, carryIn: 0, spent: 10001).status, .over)
        XCTAssertEqual(BudgetMonth(month: 1, budget: 0, carryIn: 0, spent: 1).status, .over)
        XCTAssertEqual(BudgetMonth(month: 1, budget: 0, carryIn: 0, spent: 0).status, .ok)
    }

    func testYearRange() {
        // Jedes Jahr der Datenbank-Spanne ist planbar – auch ohne Buchungen oder Budgets.
        XCTAssertTrue(BudgetService.isValidYear(BudgetService.minYear))
        XCTAssertTrue(BudgetService.isValidYear(BudgetService.maxYear))
        XCTAssertTrue(BudgetService.isValidYear(2022))
        XCTAssertFalse(BudgetService.isValidYear(BudgetService.minYear - 1))
        XCTAssertFalse(BudgetService.isValidYear(BudgetService.maxYear + 1))
    }
}

final class KeywordStrategyTests: XCTestCase {
    private func rule(_ id: Int64, _ keyword: String, category: Int64, kind: Kind = .expense, active: Bool = true) -> KeywordRule {
        KeywordRule(id: id, keyword: keyword, categoryID: category, categoryName: "K\(category)", kind: kind, categoryIsActive: active)
    }

    func testMatchesCaseInsensitively() {
        let result = KeywordStrategy().suggest(description: "REWE Markt 1234", kind: .expense, rules: [rule(1, "rewe", category: 7)])
        XCTAssertEqual(result, 7)
    }

    func testLongestKeywordWins() {
        let rules = [rule(1, "rewe", category: 7), rule(2, "rewe tierfutter", category: 9)]
        XCTAssertEqual(KeywordStrategy().suggest(description: "REWE Tierfutter", kind: .expense, rules: rules), 9)
    }

    func testIgnoresWrongKindInactiveCategoriesAndEmptyText() {
        let strategy = KeywordStrategy()
        XCTAssertNil(strategy.suggest(description: "rewe", kind: .income, rules: [rule(1, "rewe", category: 7)]))
        XCTAssertNil(strategy.suggest(description: "rewe", kind: .expense, rules: [rule(1, "rewe", category: 7, active: false)]))
        XCTAssertNil(strategy.suggest(description: "   ", kind: .expense, rules: [rule(1, "rewe", category: 7)]))
        XCTAssertNil(strategy.suggest(description: "unbekannt", kind: .expense, rules: [rule(1, "rewe", category: 7)]))
    }
}
