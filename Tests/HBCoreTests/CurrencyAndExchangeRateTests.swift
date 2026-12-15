import XCTest
@testable import HBCore

/// Währungs-Wechselkurs: Umrechnung, Eingabe („0,9234“), Anzeige und Plausibilitätsgrenzen.
final class ExchangeRateTests: XCTestCase {
    func testConversionRoundsCommercially() {
        let usd = ExchangeRate(ppm: 923_456)                    // 1 USD = 0,923456 €
        XCTAssertEqual(usd.euroCents(from: 8500), 7849)         // 85,00 $ → 78,49 €
        XCTAssertEqual(ExchangeRate(ppm: 500_000).euroCents(from: 3), 2)   // 1,5 Cent → 2 (kaufmännisch)
        XCTAssertEqual(ExchangeRate.unit.euroCents(from: 12_345), 12_345)  // EUR rechnet nichts um
        XCTAssertEqual(usd.euroCents(from: -8500), -7849)       // auch negative Beträge (Erstattungen)
    }

    func testParseAcceptsGermanAndEnglishNotation() throws {
        let cases: [String: Int] = ["0,9234": 923_400, "0.923456": 923_456, "1,5": 1_500_000, "1.5": 1_500_000,
                                    "0,92 €": 920_000, " 0,9 ": 900_000, "1.234": 1_234_000, "1,234": 1_234_000]
        for (text, ppm) in cases {
            XCTAssertEqual(try ExchangeRate.parse(text).ppm, ppm, "Eingabe: \(text)")
        }
    }

    func testParseRoundsToSixDigits() throws {
        XCTAssertEqual(try ExchangeRate.parse("0,9234565").ppm, 923_457)    // 7. Stelle 5 → aufrunden
        XCTAssertEqual(try ExchangeRate.parse("0,9234564").ppm, 923_456)
        XCTAssertEqual(try ExchangeRate.parse("0,9999999").ppm, 1_000_000)  // Übertrag in die Ganzzahl
        XCTAssertEqual(try ExchangeRate.parse("0,9").ppm, 900_000)
    }

    func testParseRejectsGarbageAndImplausibleRates() {
        for text in ["", "abc", "-1", "0", "1..2", "100,1", "1000000000", "€"] {
            XCTAssertThrowsError(try ExchangeRate.parse(text), "Eingabe: \(text)")
        }
        XCTAssertEqual(try? ExchangeRate.parse("100").ppm, ExchangeRate.maximumPPM)   // genau die Grenze
    }

    func testFormatUsesGermanNotationAndTrimsZeros() {
        XCTAssertEqual(ExchangeRate.format(923_456), "0,923456")
        XCTAssertEqual(ExchangeRate.format(923_400), "0,9234")
        XCTAssertEqual(ExchangeRate.format(1_000_000), "1,000000")
        XCTAssertEqual(ExchangeRate.format(1), "0,000001")
    }

    func testFormatThenParseRoundTrips() throws {
        for ppm in [1, 923_456, 999_999, 1_000_000, 1_500_000, 100_000_000] {
            XCTAssertEqual(try ExchangeRate.parse(ExchangeRate.format(ppm)).ppm, ppm)
        }
    }

    func testValidityBoundsMatchTheDatabaseRule() {
        XCTAssertFalse(ExchangeRate.isValidPPM(0))
        XCTAssertFalse(ExchangeRate.isValidPPM(-5))
        XCTAssertTrue(ExchangeRate.isValidPPM(1))
        XCTAssertTrue(ExchangeRate.isValidPPM(ExchangeRate.maximumPPM))
        XCTAssertFalse(ExchangeRate.isValidPPM(ExchangeRate.maximumPPM + 1))
    }
}

/// Währungscodes und Anzeige-Zeichen.
final class CurrencyTests: XCTestCase {
    func testCodeIsUpperCaseAndStableAsIdentifier() {
        XCTAssertEqual(Currency(code: "usd").code, "USD")
        XCTAssertEqual(Currency(code: "USD").id, "USD")
    }

    func testKnownSymbolsAndFallbackForUnknownCodes() {
        XCTAssertEqual(Currency.eur.symbol, "€")
        XCTAssertEqual(Currency(code: "USD").symbol, "$")
        XCTAssertEqual(Currency(code: "GBP").symbol, "£")
        XCTAssertEqual(Currency(code: "XYZ").symbol, "XYZ", "Unbekannt zeigt den Code")
    }

    func testCatalogStartsWithEuroAndHasUniqueCodes() {
        XCTAssertEqual(Currency.catalog.first, .eur)
        XCTAssertEqual(Set(Currency.catalog.map(\.code)).count, Currency.catalog.count)
    }
}

/// Buchungen rechnen sich mit ihrem gespeicherten Kurs in Euro um.
final class BookingCurrencyTests: XCTestCase {
    private let date = CalendarDate(iso: "2026-12-11")!

    func testEuroBookingIsUnchanged() {
        let booking = Booking(id: 1, date: date, amountCents: 12_345, kind: .expense, categoryID: 2, categoryName: "Lebensmittel", description: "")
        XCTAssertEqual(booking.currency, .eur)
        XCTAssertEqual(booking.rate, .unit)
        XCTAssertEqual(booking.euroCents, 12_345)
    }

    func testForeignBookingConvertsWithItsSnapshot() {
        let booking = Booking(id: 1, date: date, amountCents: 8500, kind: .expense, categoryID: 2, categoryName: "Reise",
                              description: "", currency: Currency(code: "USD"), rate: ExchangeRate(ppm: 923_456))
        XCTAssertEqual(booking.euroCents, 7849)
    }
}