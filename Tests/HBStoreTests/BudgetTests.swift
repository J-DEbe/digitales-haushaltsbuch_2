import XCTest
import HBCore
@testable import HBStore

final class BudgetTests: StoreTestCase {
    func testSetAndReadBudgetWithRollover() throws {
        let food = try category("Lebensmittel")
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
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.setBudget(categoryID: food.id, year: 2027, monthlyCents: Array(repeating: 10_000, count: 12))
        let january = try XCTUnwrap(try budgets.plan(year: 2027).lines.first { $0.category.id == food.id }).months[0]
        XCTAssertEqual(january.carryIn, 0)
        XCTAssertEqual(january.available, 10_000)
    }

    func testTrashedBookingsDoNotCountAsSpent() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        let id = try add("2026-03-01", 5000, .expense, food)
        try ledger.moveToTrash(id: id)
        let line = try XCTUnwrap(try budgets.plan(year: 2026).lines.first { $0.category.id == food.id })
        XCTAssertEqual(line.months[2].spent, 0)
    }

    func testValidation() throws {
        let food = try category("Lebensmittel")
        XCTAssertThrowsError(try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: [1, 2, 3]))
        XCTAssertThrowsError(try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: -1, count: 12)))
        XCTAssertThrowsError(try budgets.setBudget(categoryID: 999_999, year: 2026, monthlyCents: Array(repeating: 1, count: 12)))
    }

    func testCopyFromPreviousYear() throws {
        let food = try category("Lebensmittel")
        XCTAssertThrowsError(try budgets.copyBudgets(from: 2026, to: 2027))   // nichts zu kopieren
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: BudgetService.split(yearlyCents: 100_000))
        XCTAssertEqual(try budgets.copyBudgets(from: 2026, to: 2027), 1)
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2027).reduce(0, +), 100_000)
    }

    func testUnbudgetedSpendingIsReportedSeparately() throws {
        let food = try category("Lebensmittel")
        try add("2026-04-01", 2500, .expense, food)
        let plan = try budgets.plan(year: 2026)
        XCTAssertNil(plan.lines.first { $0.category.id == food.id })   // kein Budget → nicht im Plan
        let line = try XCTUnwrap(plan.unbudgeted.first { $0.category.id == food.id })
        XCTAssertFalse(line.hasBudget)
        XCTAssertEqual(line.months[3].status, .over)
    }

    func testPlanShowsOnlyBudgetedCategories() throws {
        let food = try category("Lebensmittel")
        _ = try category("Miete")   // aktiv, aber nie budgetiert → nicht sichtbar
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        let plan = try budgets.plan(year: 2026)
        XCTAssertEqual(plan.lines.map(\.category.id), [food.id])
    }

    func testBudgetOfInactiveCategoryStaysVisible() throws {
        // Jahres-Historie: Eine deaktivierte Kategorie zeigt ihr Budget ihres Jahres weiterhin.
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try ledger.setCategoryActive(id: food.id, isActive: false)
        let plan = try budgets.plan(year: 2026)
        XCTAssertNotNil(plan.lines.first { $0.category.id == food.id })
    }

    func testAddBudgetsSeedsFromPreviousYear() throws {
        let food = try category("Lebensmittel")
        let car = try category("Auto")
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
        let food = try category("Lebensmittel")
        XCTAssertEqual(try budgets.addBudgets(categoryIDs: [food.id], year: 2027), 1)
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2027), Array(repeating: 0, count: 12))
    }

    func testAddBudgetsAllowsIncomeCategory() throws {
        let salary = try category("Gehalt")
        XCTAssertEqual(try budgets.addBudgets(categoryIDs: [salary.id], year: 2026), 1)
    }

    /// `spent` ist Ausgaben minus Einnahmen derselben Kategorie (negativ möglich).
    func testSpentIsNetOfIncomeAndExpense() throws {
        let shared = try category("Nebenkosten")
        try budgets.setBudget(categoryID: shared.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-10", 13_000, .expense, shared)
        try add("2026-01-11", 5_000, .income, shared)
        let line = try XCTUnwrap(try budgets.plan(year: 2026).lines.first { $0.category.id == shared.id })
        XCTAssertEqual(line.months[0].spent, 8_000)
        XCTAssertEqual(line.months[0].status, .warning, "80 % des verfügbaren Betrags")
        try add("2026-02-10", 1_000, .income, shared)
        let feb = try XCTUnwrap(try budgets.plan(year: 2026).lines.first { $0.category.id == shared.id }).months[1]
        XCTAssertEqual(feb.spent, -1_000)
        XCTAssertEqual(feb.status, .ok, "Negatives Netto-Verbrauch ist nie überzogen")
    }

    /// `unbudgeted` listet nur Kategorien mit Ausgaben – reine Einnahmen verbrauchen nichts.
    func testUnbudgetedOnlyListsCategoriesWithExpenses() throws {
        let salary = try category("Gehalt")
        try add("2026-01-10", 300_000, .income, salary)
        let plan = try budgets.plan(year: 2026)
        XCTAssertTrue(plan.unbudgeted.isEmpty)
    }

    func testRemoveBudgetOnlyAffectsOneYear() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.setBudget(categoryID: food.id, year: 2027, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.removeBudget(categoryID: food.id, year: 2026)
        XCTAssertTrue(try budgets.plan(year: 2026).lines.isEmpty)
        XCTAssertEqual(try budgets.plan(year: 2027).lines.count, 1)
    }

    func testRemoveBudgetAllowsIncomeCategory() throws {
        let salary = try category("Gehalt")
        try budgets.setBudget(categoryID: salary.id, year: 2026, monthlyCents: Array(repeating: 1, count: 12))
        try budgets.removeBudget(categoryID: salary.id, year: 2026)
        XCTAssertTrue(try budgets.plan(year: 2026).lines.isEmpty)
    }

    func testBudgetYearsIncludeBudgetYearsAndCurrentYear() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2019, monthlyCents: Array(repeating: 10_000, count: 12))
        let years = try budgets.budgetYears()
        XCTAssertEqual(years.first, max(CalendarDate.today.year + 1, 2019))   // neueste zuerst
        XCTAssertTrue(years.contains(CalendarDate.today.year))
        XCTAssertTrue(years.contains(2019))
        XCTAssertEqual(Set(years).count, years.count)                        // keine Duplikate
    }

    func testBudgetYearsIncludeBookingYears() throws {
        // Jahre mit Buchungen sind erreichbar – auch ohne Budgets (Nachtragen historischer Budgets).
        let food = try category("Lebensmittel")
        try add("2022-05-01", 500, .expense, food)
        XCTAssertTrue(try budgets.budgetYears().contains(2022))
        XCTAssertTrue(try budgets.plan(year: 2022).lines.isEmpty)            // aber noch ohne Budget
    }

    func testWriteRejectsOutOfRangeYears() throws {
        let food = try category("Lebensmittel")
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
        let food = try category("Lebensmittel")
        XCTAssertEqual(try budgets.addBudgets(categoryIDs: [food.id], year: 2022), 1)
        try budgets.setBudget(categoryID: food.id, year: 2022, monthlyCents: BudgetService.split(yearlyCents: 120_000))
        let line = try XCTUnwrap(try budgets.plan(year: 2022).lines.first { $0.category.id == food.id })
        XCTAssertEqual(line.yearBudget, 120_000)
        XCTAssertTrue(try budgets.budgetYears().contains(2022))
    }

    // MARK: Übertrags-Regeln (BudgetPolicy)

    func testPolicyDefaultsToStandardWithoutOwnEntry() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        XCTAssertEqual(try budgets.policy(categoryID: food.id, year: 2026), .standard)
    }

    func testPolicyRoundTripAndEffectOnPlan() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        let off = BudgetPolicy(carryUnused: false)
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: off)
        XCTAssertEqual(try budgets.policy(categoryID: food.id, year: 2026), off)
        // Übriges aus Januar bleibt liegen: Februar hat nur sein eigenes Budget.
        try add("2026-01-10", 4000, .expense, food)
        let line = try XCTUnwrap(try budgets.plan(year: 2026).lines.first { $0.category.id == food.id })
        XCTAssertEqual(line.months[1].carryIn, 0)
        XCTAssertEqual(line.months[1].available, 10_000)
        // Andere Jahre sind unberührt (Standard-Regeln).
        XCTAssertEqual(try budgets.policy(categoryID: food.id, year: 2027), .standard)
    }

    func testRemoveBudgetDropsPolicy() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryUnused: false))
        try budgets.removeBudget(categoryID: food.id, year: 2026)
        XCTAssertEqual(try budgets.policy(categoryID: food.id, year: 2026), .standard)
    }

    func testAddBudgetsStoresPolicy() throws {
        let food = try category("Lebensmittel")
        let policy = BudgetPolicy(carryUnused: false, carryOverspend: false)
        _ = try budgets.addBudgets(categoryIDs: [food.id], year: 2026, policy: policy)
        XCTAssertEqual(try budgets.policy(categoryID: food.id, year: 2026), policy)
    }

    func testCopyBudgetsCopiesPolicies() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryUnused: false))
        // Ziel hat erst eine eigene (später zu ersetzende) Regel:
        try budgets.setBudget(categoryID: food.id, year: 2027, monthlyCents: Array(repeating: 0, count: 12))
        try budgets.setPolicy(categoryID: food.id, year: 2027, policy: .standard)
        XCTAssertEqual(try budgets.copyBudgets(from: 2026, to: 2027), 1)
        XCTAssertEqual(try budgets.policy(categoryID: food.id, year: 2027), BudgetPolicy(carryUnused: false))
    }

    func testReassignBudgetsMovesPolicyWithoutOverwriting() throws {
        let food = try category("Lebensmittel")
        let car = try category("Auto")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        let moved = BudgetPolicy(carryUnused: false, carryOverspend: false, warnOnOverspend: false)
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: moved)
        // Ziel hat keine eigene Regel → übernimmt die Quelle.
        try manager.budgets.reassignBudgets(from: food.id, to: car.id)
        XCTAssertEqual(try budgets.policy(categoryID: car.id, year: 2026), moved)
        XCTAssertEqual(try budgets.policy(categoryID: food.id, year: 2026), .standard)
        // Ziel mit eigener Regel → theirs bleibt.
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryUnused: false))
        try budgets.setPolicy(categoryID: car.id, year: 2026, policy: .standard)
        try manager.budgets.reassignBudgets(from: food.id, to: car.id)
        XCTAssertEqual(try budgets.policy(categoryID: car.id, year: 2026), .standard)
    }

    func testCategoryWithPolicyCannotBeDeleted() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.removeBudget(categoryID: food.id, year: 2026)          // Budgets weg …
        try budgets.setPolicy(categoryID: food.id, year: 2027, policy: .standard)   // … Regel bleibt (anderes Jahr)
        XCTAssertThrowsError(try ledger.deleteCategory(id: food.id))
    }

    // MARK: Überzüge auffangen

    func testOverspentMonthDetectsOverrunRespectingPolicy() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-15", 13_000, .expense, food)
        // Januar ist überzogen (13000 > 10000), Februar nicht.
        let january = try XCTUnwrap(try budgets.overspentMonth(categoryID: food.id, year: 2026, month: 1))
        XCTAssertEqual(january.spent - january.available, 3000)
        XCTAssertNil(try budgets.overspentMonth(categoryID: food.id, year: 2026, month: 2))
        // Warneinstellung aus: Warnung bleibt aus, Überzug ist trotzdem da.
        try budgets.setPolicy(categoryID: food.id, year: 2026,
                              policy: BudgetPolicy(carryUnused: true, carryOverspend: true, warnOnOverspend: false))
        XCTAssertNil(try budgets.overspendWarning(categoryID: food.id, year: 2026, month: 1))
        // Warnung wieder an: Warnt.
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: .standard)
        XCTAssertNotNil(try budgets.overspendWarning(categoryID: food.id, year: 2026, month: 1))
    }

    func testSpreadOverrunShrinksFollowMonthsEvenly() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-15", 13_000, .expense, food)   // Überzug: 3000
        // Ohne automatischen Überzugs-Carry ist Februar 10000 verfügbar → Überzug zählt in Januar.
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryOverspend: false))
        try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1, action: .spreadOverrun(scope: .allFollowMonths))
        // 3000 auf Feb–Dez (11 Monate): je -272, Rest-Cents (-8) in den ersten Folgemonaten.
        let months = try budgets.monthlyBudget(categoryID: food.id, year: 2026)
        XCTAssertEqual(months[0], 10_000)   // Januar bleibt, wie er ist
        XCTAssertEqual(months[1], 10_000 - 273)
        XCTAssertEqual(months[8], 10_000 - 273)
        XCTAssertEqual(months[9], 10_000 - 272)
        XCTAssertEqual(months.reduce(0, +), 120_000 - 3000)   // jeder Cent accounted
    }

    func testIncreaseYearlyGrowsFollowMonths() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1, action: .increaseYearly(cents: 3000))
        let months = try budgets.monthlyBudget(categoryID: food.id, year: 2026)
        XCTAssertEqual(months[0], 10_000)
        XCTAssertEqual(months[1], 10_000 + 272)
        XCTAssertEqual(months[11], 10_000 + 272 + 8)   // Rest im letzten Folgemonat
        XCTAssertEqual(months.reduce(0, +), 123_000)
    }

    func testSpreadOverrunFailsWhenFollowMonthsTooSmall() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026,
                              monthlyCents: [10_000] + Array(repeating: 0, count: 11))
        try add("2026-01-15", 13_000, .expense, food)
        // Ohne Auto-Carry, damit hier die Kapazität scheitert (nicht die Automatik-Regel).
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryOverspend: false))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .allFollowMonths)))
        // Erhöhen funktioniert immer (Start bei 0 möglich).
        XCTAssertNoThrow(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                    action: .increaseYearly(cents: 1)))
    }

    func testOverspendActionValidatesInput() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        // Kein Überzug in diesem Monat → Aktion lehnt ab.
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .allFollowMonths)))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 13,
                                                        action: .increaseYearly(cents: 100)))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .increaseYearly(cents: 0)))
    }

    func testSpreadOverrunOnSubsetCutsOnlyChosenMonths() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-15", 13_000, .expense, food)   // Überzug: 3000
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryOverspend: false))
        // Nur Februar + März wählen: 3000 geteilt = je 1500, alle anderen Monate unberührt.
        try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                   action: .spreadOverrun(scope: .months([2, 3])))
        let months = try budgets.monthlyBudget(categoryID: food.id, year: 2026)
        XCTAssertEqual(months[0], 10_000)    // Januar bleibt
        XCTAssertEqual(months[1], 8_500)     // Februar
        XCTAssertEqual(months[2], 8_500)     // März
        XCTAssertEqual(months[3], 10_000)    // April …
        XCTAssertEqual(months[11], 10_000)   // … bis Dezember unberührt
        XCTAssertEqual(months.reduce(0, +), 120_000 - 3_000)   // jeder Cent accounted
    }

    func testSpreadOverrunRejectsInvalidScope() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-15", 13_000, .expense, food)   // überzogen: Januar (Überzug 3000)
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryOverspend: false))
        // Monat ≤ Überzug-Monat, außerhalb 1–12, leer, Duplikat → alles abgelehnt.
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .months([1]))))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .months([0]))))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .months([]))))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .months([2, 2]))))
        // Gültig: ein Folgemonat nach dem Überzug genügt (sofern er aufnehmen kann).
        XCTAssertNoThrow(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                    action: .spreadOverrun(scope: .months([12]))))
    }

    func testSpreadOverrunSubsetTooSmallThrows() throws {
        let food = try category("Lebensmittel")
        // Februar hat nur 1000 – der Überzug 3000 lässt sich nicht allein dort verteilen.
        try budgets.setBudget(categoryID: food.id, year: 2026,
                              monthlyCents: [10_000, 1_000] + Array(repeating: 10_000, count: 10))
        try add("2026-01-15", 13_000, .expense, food)
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryOverspend: false))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .months([2]))))
        // Mit einem zweiten (großen) Monat reicht die Kapazität aus – und die Ablehnung
        // hat oben nichts verändert (die Monate sind unverändert).
        XCTAssertNoThrow(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                    action: .spreadOverrun(scope: .months([2, 3]))))
    }

    func testDecemberOverspendHasNoFollowMonths() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        // Monate unabhängig, damit Dezember nicht durch Überträge aufgefüllt wird.
        try budgets.setPolicy(categoryID: food.id, year: 2026,
                              policy: BudgetPolicy(carryUnused: false, carryOverspend: false))
        try add("2026-12-15", 13_000, .expense, food)   // Dezember überzogen um 3000
        // Erhöhen und Verteilen haben keine Folgemonate → ehrliche Ablehnung (kein stilles Nichts).
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 12,
                                                        action: .increaseYearly(cents: 3_000)))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 12,
                                                        action: .spreadOverrun(scope: .allFollowMonths)))
    }

    func testSpreadRejectedWhenCarryOverspendActive() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-15", 13_000, .expense, food)   // Überzug: 3000
        // Standard-Policy überträgt Überzüge automatisch: Verteilen würde doppelt abbuchen
        // (einmal carried, einmal aus den gespeicherten Beträgen gekürzt) – die Domäne lehnt ab,
        // egal mit welcher Scope oder Anrechnung.
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .allFollowMonths)))
        XCTAssertThrowsError(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                        action: .spreadOverrun(scope: .months([2, 3]),
                                                                               offsetUnused: true)))
        // Erhöhen bleibt zulässig: Es gleicht den Carry aus (Betrag wächst, Carry mindert
        // das Verfügbare) – keine Doppelbuchung.
        XCTAssertNoThrow(try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 1,
                                                    action: .increaseYearly(cents: 1)))
    }

    func testSpreadCanOffsetUncarriedUnusedRemainders() throws {
        let food = try category("Lebensmittel")
        let rent = try category("Miete")
        for category in [food, rent] {
            try budgets.setBudget(categoryID: category.id, year: 2026,
                                  monthlyCents: Array(repeating: 10_000, count: 12))
        }
        // Januar unterausgegeben, Februar um 3000 überzogen; nichts wird übertragen.
        try add("2026-01-15", 9_000, .expense, food)    // Januar: 1000 übrig
        try add("2026-02-15", 13_000, .expense, food)   // Februar: Überzug 3000
        try add("2026-01-15", 7_000, .expense, rent)    // Januar: 3000 übrig
        try add("2026-02-15", 13_000, .expense, rent)   // Februar: Überzug 3000
        for category in [food, rent] {
            try budgets.setPolicy(categoryID: category.id, year: 2026,
                                  policy: BudgetPolicy(carryUnused: false, carryOverspend: false))
        }
        // Ohne Anrechnung: März nimmt die vollen 3000.
        try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 2,
                                   action: .spreadOverrun(scope: .months([3])))
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2026)[2], 7_000)
        // Teil-Anrechnung: die 1000 Übrigen aus Januar zahlen zuerst → nur 2000 zu verteilen.
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 2,
                                   action: .spreadOverrun(scope: .months([3]), offsetUnused: true))
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2026)[2], 8_000)
        // Volle Deckung: die 3000 Übrigen decken den Überzug komplett → nichts wird gekürzt.
        try budgets.applyOverspend(categoryID: rent.id, year: 2026, month: 2,
                                   action: .spreadOverrun(scope: .months([3]), offsetUnused: true))
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: rent.id, year: 2026)[2], 10_000)
    }

    func testSpreadOffsetIsNoopWhenUnusedAlreadyCarries() throws {
        let food = try category("Lebensmittel")
        try budgets.setBudget(categoryID: food.id, year: 2026, monthlyCents: Array(repeating: 10_000, count: 12))
        try add("2026-01-15", 7_000, .expense, food)    // Januar: 3000 übrig …
        try add("2026-02-15", 14_000, .expense, food)   // … übertragen: Februar verfügbar 13000, überzogen um 1000
        try budgets.setPolicy(categoryID: food.id, year: 2026, policy: BudgetPolicy(carryOverspend: false))
        // Die Übrigen stecken längst im Überzug – die Anrechnung darf sie nicht noch einmal
        // gutschreiben (sie ist hier automatisch 0, der Kürzungsbetrag bleibt 1000).
        try budgets.applyOverspend(categoryID: food.id, year: 2026, month: 2,
                                   action: .spreadOverrun(scope: .months([3]), offsetUnused: true))
        XCTAssertEqual(try budgets.monthlyBudget(categoryID: food.id, year: 2026)[2], 9_000)
    }
}
