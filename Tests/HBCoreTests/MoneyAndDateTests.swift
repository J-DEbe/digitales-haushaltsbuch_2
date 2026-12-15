import XCTest
@testable import HBCore

final class MoneyTests: XCTestCase {
    func testFormat() {
        XCTAssertEqual(Money.format(123456), "1.234,56 €")
        XCTAssertEqual(Money.format(5), "0,05 €")
        XCTAssertEqual(Money.format(-250), "-2,50 €")
        XCTAssertEqual(Money.format(100_000_000), "1.000.000,00 €")
        XCTAssertEqual(Money.format(123456, symbol: false), "1.234,56")
    }

    func testParseAcceptsGermanAndEnglishNotation() throws {
        let cases: [String: Int] = ["1.234,56": 123456, "12,5": 1250, "1234.56": 123456, "1,234.56": 123456,
                                    "9,99 €": 999, "  7 ": 700, "-9,99": -999, "1.234": 123400, "0,005": 1]
        for (text, expected) in cases {
            XCTAssertEqual(try Money.parse(text), expected, "Eingabe: \(text)")
        }
    }

    func testParseRejectsGarbage() {
        for text in ["", "abc", "1,2,3", "NaN", "1e5", "12,345,678x", "1.", ".5"] {
            XCTAssertThrowsError(try Money.parse(text), "Eingabe: \(text)")
        }
    }

    func testFormatThenParseRoundTrips() throws {
        for cents in [0, 1, 99, 100, 123456, 99_999_999] {
            XCTAssertEqual(try Money.parse(Money.format(cents, symbol: false)), cents)
        }
    }

    func testFormatWithForeignCurrency() {
        XCTAssertEqual(Money.format(8500, currency: Currency(code: "USD")), "85,00 $")
        XCTAssertEqual(Money.format(123456, currency: .eur), "1.234,56 €")
        XCTAssertEqual(Money.format(8500, currency: Currency(code: "USD"), symbol: false), "85,00")
        XCTAssertEqual(Money.format(-250, currency: Currency(code: "GBP")), "-2,50 £")
    }

    func testParseIgnoresDollarSign() throws {
        XCTAssertEqual(try Money.parse("$12,5"), 1250)
        XCTAssertEqual(try Money.parse("12,5 $"), 1250)
    }
}

final class CalendarDateTests: XCTestCase {
    func testValidation() {
        XCTAssertNotNil(CalendarDate(year: 2024, month: 2, day: 29))
        XCTAssertNil(CalendarDate(year: 2026, month: 2, day: 29))
        XCTAssertNil(CalendarDate(year: 2026, month: 13, day: 1))
        XCTAssertNil(CalendarDate(year: 2026, month: 4, day: 31))
    }

    func testIsoRoundTrip() {
        let date = CalendarDate(year: 2026, month: 12, day: 11)!
        XCTAssertEqual(date.iso, "2026-12-11")
        XCTAssertEqual(CalendarDate(iso: "2026-12-11"), date)
        XCTAssertEqual(date.germanString, "11.12.2026")
        XCTAssertNil(CalendarDate(iso: "gestern"))
        XCTAssertNil(CalendarDate(iso: "2026-02-30"))
        XCTAssertNil(CalendarDate(iso: "+026-12-11"))
    }

    func testOrdering() {
        XCTAssertLessThan(CalendarDate(iso: "2026-01-31")!, CalendarDate(iso: "2026-02-01")!)
        XCTAssertLessThan(CalendarDate(iso: "2025-12-31")!, CalendarDate(iso: "2026-01-01")!)
    }

    func testDateConversionKeepsTheDay() {
        let date = CalendarDate(year: 2026, month: 3, day: 29)!   // Tag der Zeitumstellung
        XCTAssertEqual(CalendarDate(date.date), date)
    }

    func testRangesAreHalfOpen() {
        XCTAssertEqual(DateRange.month(2026, 12).end.iso, "2027-01-01")
        XCTAssertEqual(DateRange.month(2026, 2).end.iso, "2026-03-01")
        XCTAssertEqual(DateRange.year(2026).start.iso, "2026-01-01")
        XCTAssertEqual(DateRange.year(2026).end.iso, "2027-01-01")
    }
}
