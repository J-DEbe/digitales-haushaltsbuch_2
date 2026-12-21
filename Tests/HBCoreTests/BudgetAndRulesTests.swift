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
        let months = BudgetService.rollover(budget: Array(repeating: 10000, count: 12), spent: padded([13000]),
                                            policy: BudgetPolicy(carryOverspend: false))
        XCTAssertEqual(months[1].carryIn, 0)
        XCTAssertEqual(months[1].available, 10000)
        // Übriges aus anderen Monaten wird (carryUnused an) trotzdem übertragen:
        // Februar ist leer → 10000 übrig → März bekommt sie.
        XCTAssertEqual(months[2].carryIn, 10000)
    }

    func testUnusedCarryCanBeSwitchedOff() {
        // Wunschfall „nicht automatisch mehr": Übriges bleibt liegen, Überziehungen mindern weiter.
        let months = BudgetService.rollover(budget: Array(repeating: 10000, count: 12), spent: padded([4000, 12000]),
                                            policy: BudgetPolicy(carryUnused: false))
        XCTAssertEqual(months[1].carryIn, 0)          // 6000 Übriges aus Januar werden NICHT übertragen
        XCTAssertEqual(months[1].available, 10000)
        XCTAssertEqual(months[2].carryIn, -2000)     // Überzug aus Februar mindert März (Standard an)
    }

    func testMonthsCanBeFullyIndependent() {
        let months = BudgetService.rollover(budget: Array(repeating: 10000, count: 12), spent: padded([4000, 13000]),
                                            policy: BudgetPolicy(carryUnused: false, carryOverspend: false))
        for month in months { XCTAssertEqual(month.carryIn, 0) }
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

    func testAdjustSpreadsBothWaysAndKeepsEveryCent() {
        let months = Array(repeating: 10_000, count: 11)
        // Zuschlag: 5000 über 11 Monate → je 454, Rest (6) im letzten Monat.
        let up = BudgetService.adjust(months: months, by: 5000)
        XCTAssertEqual(up.reduce(0, +), 110_000 + 5000)
        XCTAssertEqual(up[0], 10_454)
        XCTAssertEqual(up[10], 10_454 + 6)
        // Kürzung: 5000 → je 454, Rest (6) in den ersten Monaten abgezogen.
        let down = BudgetService.adjust(months: months, by: -5000)
        XCTAssertEqual(down.reduce(0, +), 110_000 - 5000)
        XCTAssertEqual(down[0], 10_000 - 455)   // Rest-Cents (11×454 = 4994, fehlen 6 → erste Monate)
        XCTAssertEqual(down[1], 10_000 - 455)
        // Leere Liste bleibt leer.
        XCTAssertEqual(BudgetService.adjust(months: [], by: -100), [])
    }

    func testAdjustNeverGoesBelowZero() {
        // Kürzen kann nicht, was die Monate nicht hergeben: nur so weit möglich.
        let months = [100, 0, 0]
        let result = BudgetService.adjust(months: months, by: -1000)
        XCTAssertEqual(result, [0, 0, 0])
        // Zuschlag auf leere Monate funktioniert ganz normal.
        XCTAssertEqual(BudgetService.adjust(months: [0, 0], by: 500), [250, 250])
    }

    func testProgressTargetFollowsTheMonthlySpread() {
        // 900 von 1000 für Januar geplant; am 31. Januar (dayFraction 1) sollen 90 % planmäßig sein.
        let budgets = [900] + Array(repeating: 10, count: 10) + [0]   // Summe 1000
        let ok = BudgetProgress(spentCents: 900, monthlyBudgets: budgets, targetMonth: 1, dayFraction: 1)!
        XCTAssertEqual(ok.targetFraction, 0.9, accuracy: 0.0001)
        XCTAssertEqual(ok.usedFraction, 0.9, accuracy: 0.0001)
        XCTAssertFalse(ok.overTarget)     // gleich viel wie geplant → noch nicht über
        // Ein Cent mehr → über der Soll-Linie.
        let over = BudgetProgress(spentCents: 901, monthlyBudgets: budgets, targetMonth: 1, dayFraction: 1)!
        XCTAssertTrue(over.overTarget)
        // Tagesgenau: am 15. Januar (Hälfte) ist die Hälfte der 90 % fällig.
        let midJanuary = BudgetProgress(spentCents: 0, monthlyBudgets: budgets, targetMonth: 1, dayFraction: 0.5)!
        XCTAssertEqual(midJanuary.targetFraction, 0.45, accuracy: 0.0001)
        // Später im Jahr wächst das Soll: bis Dezember (voll) ist das ganze Budget fällig.
        let december = BudgetProgress(spentCents: 0, monthlyBudgets: budgets, targetMonth: 12)!
        XCTAssertEqual(december.targetFraction, 1.0, accuracy: 0.0001)
        // Gleichmäßig verteilt (1000 je Monat): am 31.03. sind 3/12 planmäßig, am 15.03. 2,5/12.
        let monthly = Array(repeating: 1000, count: 12)
        let even = BudgetProgress(spentCents: 12_000, monthlyBudgets: monthly, targetMonth: 3, dayFraction: 1)!
        XCTAssertEqual(even.targetFraction, 0.25, accuracy: 0.0001)
        XCTAssertTrue(even.overTarget)    // nach 3 Monaten das ganze Jahr verbraucht
        let midMarch = BudgetProgress(spentCents: 0, monthlyBudgets: monthly, targetMonth: 3, dayFraction: 0.5)!
        XCTAssertEqual(midMarch.targetFraction, 2.5 / 12, accuracy: 0.0001)
        // Tagesanteil wird auf 0 … 1 geklemmt.
        let clamped = BudgetProgress(spentCents: 0, monthlyBudgets: monthly, targetMonth: 3, dayFraction: 5)!
        XCTAssertEqual(clamped.targetFraction, 0.25, accuracy: 0.0001)
    }

    func testProgressWithoutYearBudgetIsNil() {
        XCTAssertNil(BudgetProgress(spentCents: 500, monthlyBudgets: Array(repeating: 0, count: 12), targetMonth: 6))
    }

    func testTargetMonthRule() throws {
        let today = try XCTUnwrap(CalendarDate(year: 2026, month: 12, day: 18))
        XCTAssertEqual(BudgetService.targetMonth(year: 2024, today: today), 12)   // fertig
        XCTAssertEqual(BudgetService.targetMonth(year: 2026, today: today), 12)   // laufendes Jahr
        let june = try XCTUnwrap(CalendarDate(year: 2026, month: 6, day: 1))
        XCTAssertEqual(BudgetService.targetMonth(year: 2026, today: june), 6)
        XCTAssertNil(BudgetService.targetMonth(year: 2027, today: today))         // Zukunft: nichts vergangen
    }

    func testElapsedIsDayExact() throws {
        // Vergangenes Jahr: fertig, voller Anteil.
        let today = try XCTUnwrap(CalendarDate(year: 2026, month: 12, day: 18))
        let past = BudgetService.elapsed(year: 2024, today: today)
        XCTAssertEqual(past?.month, 12)
        XCTAssertEqual(past?.dayFraction, 1)
        // Laufendes Jahr: aktueller Monat, Tagesanteil = Tag ÷ Tage im Monat (Dezember: 31).
        let current = BudgetService.elapsed(year: 2026, today: today)
        XCTAssertEqual(current?.month, 12)
        XCTAssertEqual(current?.dayFraction ?? 0, 18.0 / 31.0, accuracy: 0.0001)
        // Februar schaltet: 2024 ist ein Schaltjahr (29 Tage).
        let leap = try XCTUnwrap(CalendarDate(year: 2024, month: 2, day: 14))
        let leapElapsed = BudgetService.elapsed(year: 2024, today: leap)
        XCTAssertEqual(leapElapsed?.dayFraction ?? 0, 14.0 / 29.0, accuracy: 0.0001)
        // Zukunft: nichts vergangen.
        XCTAssertNil(BudgetService.elapsed(year: 2027, today: today))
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
    private func rule(_ id: Int64, _ keyword: String, category: Int64, active: Bool = true) -> KeywordRule {
        KeywordRule(id: id, keyword: keyword, categoryID: category, categoryName: "K\(category)", categoryIsActive: active)
    }

    func testMatchesCaseInsensitively() {
        let result = KeywordStrategy().suggest(description: "REWE Markt 1234", rules: [rule(1, "rewe", category: 7)])
        XCTAssertEqual(result, 7)
    }

    func testLongestKeywordWins() {
        let rules = [rule(1, "rewe", category: 7), rule(2, "rewe tierfutter", category: 9)]
        XCTAssertEqual(KeywordStrategy().suggest(description: "REWE Tierfutter", rules: rules), 9)
    }

    func testIgnoresInactiveCategoriesAndEmptyText() {
        let strategy = KeywordStrategy()
        XCTAssertNil(strategy.suggest(description: "rewe", rules: [rule(1, "rewe", category: 7, active: false)]))
        XCTAssertNil(strategy.suggest(description: "   ", rules: [rule(1, "rewe", category: 7)]))
        XCTAssertNil(strategy.suggest(description: "unbekannt", rules: [rule(1, "rewe", category: 7)]))
    }

    func testSuggestionIsKindNeutral() {
        // Dieselbe Regel schlägt die Kategorie für Einnahme- und Ausgabe-Buchungen vor.
        let rules = [rule(1, "rewe", category: 7)]
        XCTAssertEqual(KeywordStrategy().suggest(description: "REWE", rules: rules), 7)
    }
}
