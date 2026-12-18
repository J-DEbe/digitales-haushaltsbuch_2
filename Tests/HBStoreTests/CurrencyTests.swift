import XCTest
import HBCore
@testable import HBStore

/// Fremdwährungen: Kurs-Schnappschuss je Buchung, Umrechnung in Euro, Kursvorschläge.
final class CurrencyTests: StoreTestCase {
    private let usd = Currency(code: "USD")
    private let rate = ExchangeRate(ppm: 923_456)   // 1 USD = 0,923456 €

    func testForeignCurrencyRequiresAPlausibleRate() throws {
        let food = try category("Lebensmittel", .expense)
        XCTAssertThrowsError(try add("2026-12-01", 8500, .expense, food, currency: usd),
                            "Fremdwährung ohne Kurs wird abgelehnt")
        XCTAssertThrowsError(try add("2026-12-01", 8500, .expense, food, currency: usd, rate: ExchangeRate(ppm: 0)),
                            "Kurs 0 wird abgelehnt")
        // EUR braucht keinen Kurs – auch nicht wenn einer mitgegeben wird.
        let id = try add("2026-12-01", 100, .expense, food, currency: .eur, rate: rate)
        XCTAssertEqual(try XCTUnwrap(try ledger.bookings().first { $0.id == id }).rate, .unit)
    }

    func testCurrencyAndRateSurviveTheRoundTrip() throws {
        let food = try category("Lebensmittel", .expense)
        let id = try add("2026-12-01", 8500, .expense, food, "Amazon", currency: usd, rate: rate)
        let booking = try XCTUnwrap(try ledger.bookings().first { $0.id == id })
        XCTAssertEqual(booking.currency, usd)
        XCTAssertEqual(booking.rate, rate)
        XCTAssertEqual(booking.amountCents, 8500)          // Originalbetrag bleibt in USD
        XCTAssertEqual(booking.euroCents, 7849)            // ≈ 78,49 €

        // Bearbeiten: Währung und neuer Kurs werden gespeichert.
        try ledger.save(BookingDraft(id: id, date: CalendarDate(iso: "2026-12-02")!, amountCents: 1000,
                                     kind: .expense, categoryID: food.id, description: "Amazon",
                                     currency: Currency(code: "GBP"), rate: ExchangeRate(ppm: 115_000)))
        let edited = try XCTUnwrap(try ledger.bookings().first { $0.id == id })
        XCTAssertEqual(edited.currency.code, "GBP")
        XCTAssertEqual(edited.rate.ppm, 115_000)
        XCTAssertEqual(edited.euroCents, 115)
    }

    /// Statistiken lesen immer Euro: `v_effective` rechnet den gespeicherten Kurs.
    func testTotalsAndReportsAreInEuro() throws {
        let salary = try category("Gehalt", .income), food = try category("Lebensmittel", .expense)
        try add("2026-12-01", 300_000, .income, salary)                          // 3000,00 €
        try add("2026-12-02", 8500, .expense, food, currency: usd, rate: rate)   // 85,00 $ → 78,49 €
        let month = try ledger.totals(year: 2026, month: 12)
        XCTAssertEqual(month.income, 300_000)
        XCTAssertEqual(month.expense, 7849)
        let report = try ledger.yearlyReport(year: 2026)
        XCTAssertEqual(report.rows.first { $0.name == "Lebensmittel" }?.total, 7849)
    }

    func testLastUsedRateSuggestsTheNewestRateOfThatCurrency() throws {
        let food = try category("Lebensmittel", .expense)
        XCTAssertNil(ledger.suggestedRate(for: usd, date: CalendarDate(iso: "2026-12-11")!), "Noch nie verwendet")
        try add("2026-11-01", 100, .expense, food, currency: usd, rate: ExchangeRate(ppm: 900_000))
        let newest = try add("2026-12-01", 200, .expense, food, currency: usd, rate: ExchangeRate(ppm: 950_000))
        XCTAssertEqual(ledger.suggestedRate(for: usd, date: CalendarDate(iso: "2026-12-11")!), ExchangeRate(ppm: 950_000))
        // Der Papierkorb zählt nicht als „zuletzt verwendet“.
        try ledger.moveToTrash(id: newest)
        XCTAssertEqual(ledger.suggestedRate(for: usd, date: CalendarDate(iso: "2026-12-11")!), ExchangeRate(ppm: 900_000))
        XCTAssertNil(ledger.suggestedRate(for: Currency(code: "CHF"), date: CalendarDate(iso: "2026-12-11")!))
    }

    /// Ohne Kursquelle gilt der Kurs der letzten Buchung; eine Quelle hat Vorrang.
    func testRateProviderHasPrecedence() throws {
        let food = try category("Lebensmittel", .expense)
        try add("2026-11-01", 100, .expense, food, currency: usd, rate: ExchangeRate(ppm: 900_000))
        let provider = FixedRateProvider(rate: ExchangeRate(ppm: 999_999))
        let service = LedgerService(repository: manager.ledger, rules: manager.rules, budgets: manager.budgets, rateProvider: provider)
        XCTAssertEqual(service.suggestedRate(for: usd, date: CalendarDate(iso: "2026-12-11")!), ExchangeRate(ppm: 999_999))
    }

    /// Test-Doppelpass: liefert immer denselben Kurs (spätere automatische Abrufe ähneln dem).
    private struct FixedRateProvider: ExchangeRateProviding {
        let rate: ExchangeRate
        func rate(currency: Currency, date: CalendarDate) throws -> ExchangeRate? { rate }
    }
}