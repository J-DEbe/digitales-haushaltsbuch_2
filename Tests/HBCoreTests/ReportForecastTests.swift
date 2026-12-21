import XCTest
@testable import HBCore

/// Prognoseregeln für die Diagramme der Auswertungen: Durchschnitt der letzten
/// bis zu drei **abgeschlossenen** Perioden mit Daten, kaufmännisch gerundet –
/// alles ohne Datenbank prüfbar.
final class ReportForecastTests: XCTestCase {
    private func row(_ id: Int64, _ name: String, _ kind: Kind, _ months: [Int]) -> ReportRow {
        let padded = months + Array(repeating: 0, count: 12 - months.count)
        return ReportRow(categoryID: id, name: name,
                         months: kind == .income ? padded : padded.map { -$0 },
                         incomeMonths: kind == .income ? padded : Array(repeating: 0, count: 12),
                         expenseMonths: kind == .expense ? padded : Array(repeating: 0, count: 12))
    }

    // MARK: average(ofLast:)

    func testAverageUsesAtMostThreeLastValues() {
        XCTAssertEqual(ReportForecast.average(ofLast: [100, 200, 300, 400]), 300)  // nur die letzten drei
        XCTAssertEqual(ReportForecast.average(ofLast: [100]), 100)                 // eine Periode
        XCTAssertEqual(ReportForecast.average(ofLast: [100, 200]), 150)            // zwei Perioden
        XCTAssertNil(ReportForecast.average(ofLast: []))
    }

    func testAverageRoundsCommercially() {
        XCTAssertEqual(ReportForecast.average(ofLast: [100, 101]), 101)       // 100,5 -> 101
        XCTAssertEqual(ReportForecast.average(ofLast: [100, 100, 101]), 100)  // 100,33 -> 100
    }

    // MARK: remainingMonths (Monatsdiagramm, Prognose bis Dezember)

    func testRemainingMonthsForecastsEachLeftMonthWithLastDataAverage() {
        let report = YearlyReport(year: 2026, rows: [
            row(1, "Gehalt", .income, [250_000, 300_000, 90_000]),
        ])
        // Laufender Monat ist März (throughMonth = 3): Grundlage sind nur Jan + Feb
        // (abgeschlossen, Ø 275000); der unvollständige März-Stand (90000) zählt NICHT mit.
        let tail = ReportForecast.remainingMonths(of: report, kind: .income, throughMonth: 3)
        XCTAssertEqual(tail, Array(repeating: 275_000, count: 9))
    }

    func testRemainingMonthsUsesJanuaryAloneWhenFebruaryIsRunning() {
        // Laufender Monat Februar -> der einzige abgeschlossene Monat ist Jan.
        let report = YearlyReport(year: 2026, rows: [row(1, "Gehalt", .income, [250_000, 70_000])])
        let tail = ReportForecast.remainingMonths(of: report, kind: .income, throughMonth: 2)
        XCTAssertEqual(tail, Array(repeating: 250_000, count: 10))
    }

    func testRemainingMonthsEmptyWithoutFinishedMonthWithData() {
        // Laufender Monat Januar: es gibt noch keinen abgeschlossenen Monat -> keine Prognose.
        let report = YearlyReport(year: 2026, rows: [row(1, "Gehalt", .income, [300_000])])
        XCTAssertTrue(ReportForecast.remainingMonths(of: report, kind: .income, throughMonth: 1).isEmpty)
    }

    func testRemainingMonthsEmptyWhenDecemberReachedOrKindAbsent() {
        let report = YearlyReport(year: 2026, rows: [row(1, "Gehalt", .income, [250_000])])
        XCTAssertTrue(ReportForecast.remainingMonths(of: report, kind: .income, throughMonth: 12).isEmpty)
        // Der Tab hat keine Ausgabenzeile -> keine Ausgabeprognose.
        XCTAssertTrue(ReportForecast.remainingMonths(of: report, kind: .expense, throughMonth: 3).isEmpty)
    }

    func testRemainingMonthsEmptyWithoutAnyDataMonth() {
        // Bis throughMonth wurde nichts gebucht -> keine belastbare Prognose.
        let report = YearlyReport(year: 2026, rows: [row(1, "Gehalt", .income, [0, 0, 0])])
        XCTAssertTrue(ReportForecast.remainingMonths(of: report, kind: .income, throughMonth: 3).isEmpty)
    }

    func testRemainingMonthsIgnoresInvalidThroughMonth() {
        let report = YearlyReport(year: 2026, rows: [row(1, "Gehalt", .income, [250_000])])
        XCTAssertTrue(ReportForecast.remainingMonths(of: report, kind: .income, throughMonth: 0).isEmpty)
        XCTAssertTrue(ReportForecast.remainingMonths(of: report, kind: .income, throughMonth: 13).isEmpty)
    }

    // MARK: nextYear (Mehrjahresdiagramm, Prognose fürs nächste Jahr)

    func testNextYearAveragesLastThreeYearsWithData() {
        func report(_ year: Int, income: Int) -> YearlyReport {
            YearlyReport(year: year, rows: [row(1, "Gehalt", .income, [income])])
        }
        let reports = [report(2023, income: 100), report(2024, income: 200),
                       report(2025, income: 300), report(2026, income: 0)]
        // 2026 ohne Daten zählt nicht mit; Ø aus 2023–2025 = 200
        XCTAssertEqual(ReportForecast.nextYear(of: reports, kind: .income), 200)
    }

    func testNextYearExcludesTheRunningYearFromTheAverage() {
        func report(_ year: Int, income: Int) -> YearlyReport {
            YearlyReport(year: year, rows: [row(1, "Gehalt", .income, [income])])
        }
        let reports = [report(2024, income: 300), report(2025, income: 400),
                       report(2026, income: 50)]   // laufendes Jahr, nur ein Bruchteil
        // Ohne Ausschluss wäre Ø aus 300/400/50 = 250; mit currentYear: 2026 zählt nicht mit.
        XCTAssertEqual(ReportForecast.nextYear(of: reports, kind: .income), 250)  // Sanity: alter Verhalten
        XCTAssertEqual(ReportForecast.nextYear(of: reports, kind: .income, currentYear: 2026), 350)
    }

    func testNextYearNilWhenOnlyTheRunningYearHasData() {
        let reports = [YearlyReport(year: 2026, rows: [row(1, "Gehalt", .income, [50])])]
        XCTAssertNil(ReportForecast.nextYear(of: reports, kind: .income, currentYear: 2026))
    }

    func testNextYearNilWithoutAnyData() {
        XCTAssertNil(ReportForecast.nextYear(of: [YearlyReport(year: 2026, rows: [])], kind: .income))
        XCTAssertNil(ReportForecast.nextYear(of: [], kind: .expense))
    }
}