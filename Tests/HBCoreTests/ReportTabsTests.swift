import XCTest
@testable import HBCore

/// Fachregeln der Auswertungs-Tabs: Kategorie-Auswahl, Summen-Nachberechnung und
/// Sichtbarkeit der Summenzeilen – alles ohne Datenbank prüfbar.
final class ReportTabsTests: XCTestCase {
    private func padded(_ values: [Int]) -> [Int] { values + Array(repeating: 0, count: 12 - values.count) }

    private func row(_ id: Int64, _ name: String, _ kind: Kind, _ months: [Int]) -> ReportRow {
        let months = padded(months)
        return ReportRow(categoryID: id, name: name,
                         months: kind == .income ? months : months.map { -$0 },
                         incomeMonths: kind == .income ? months : Array(repeating: 0, count: 12),
                         expenseMonths: kind == .expense ? months : Array(repeating: 0, count: 12))
    }

    /// Gehalt (Einnahme), Lebensmittel und Spenden (Ausgaben) – wie im Alltagsfall:
    /// Spenden soll ein Tab ausklammern können, ohne die Ausgabensumme zu verfälschen.
    private func sampleReport() -> YearlyReport {
        YearlyReport(year: 2026, rows: [
            row(1, "Gehalt", .income, [250_000]),
            row(2, "Lebensmittel", .expense, [0, 1300]),
            row(3, "Spenden", .expense, [0, 0, 5000]),
        ])
    }

    func testApplyingAllKeepsEveryRowAndTotal() throws {
        let report = sampleReport()
        let scoped = report.applying(.all)
        XCTAssertEqual(scoped.rows, report.rows)
        XCTAssertEqual(scoped.totals, report.totals)
    }

    func testApplyingExcludingRemovesRowAndRecomputesTotals() throws {
        let scoped = sampleReport().applying(.excluding(categoryIDs: [3]))
        XCTAssertEqual(scoped.rows.map(\.name), ["Gehalt", "Lebensmittel"])
        XCTAssertEqual(scoped.rows.first { $0.name == "Lebensmittel" }?.months[1], -1300, "Netto: Ausgabe als negativ")
        // Spenden zählt nicht mehr zu den Ausgaben – Saldo bleibt korrekt.
        XCTAssertEqual(scoped.totals.income, 250_000)
        XCTAssertEqual(scoped.totals.expense, 1300)
        XCTAssertEqual(scoped.totals.balance, 248_700)
        XCTAssertEqual(scoped.expenseByMonth[2], 0)
    }

    func testApplyingOnlyKeepsJustTheChosenRows() throws {
        let scoped = sampleReport().applying(.only(categoryIDs: [3]))
        XCTAssertEqual(scoped.rows.map(\.name), ["Spenden"])
        XCTAssertEqual(scoped.rows.first?.total, -5000)
        XCTAssertEqual(scoped.expenseByMonth[2], 5000)
        XCTAssertEqual(scoped.totals.expense, 5000)
        XCTAssertEqual(scoped.totals.balance, -5000)
    }

    func testUnknownCategoryIDsAreIgnored() throws {
        // Gelöschte Kategorie in „alle außer“: nichts wird ausgeschlossen.
        XCTAssertEqual(sampleReport().applying(.excluding(categoryIDs: [9999])).rows.count, 3)
        // Gelöschte Kategorie in „nur“: der Tab bleibt leer.
        XCTAssertTrue(sampleReport().applying(.only(categoryIDs: [9999])).rows.isEmpty)
    }

    func testVisibilityFlagsFollowTheChosenRows() throws {
        let report = sampleReport()
        XCTAssertTrue(report.hasIncomeRows)
        XCTAssertTrue(report.hasExpenseRows)
        let incomeOnly = report.applying(.only(categoryIDs: [1]))
        XCTAssertTrue(incomeOnly.hasIncomeRows)
        XCTAssertFalse(incomeOnly.hasExpenseRows)
        let expensesOnly = report.applying(.excluding(categoryIDs: [1]))
        XCTAssertFalse(expensesOnly.hasIncomeRows)
        XCTAssertTrue(expensesOnly.hasExpenseRows)
        let empty = YearlyReport(year: 2026, rows: [])
        XCTAssertFalse(empty.hasIncomeRows)
        XCTAssertFalse(empty.hasExpenseRows)
    }

    func testTabsSurviveJsonRoundTrip() throws {
        let tabs = [
            ReportTab(name: "Übersicht", scope: .all),
            ReportTab(name: "Spenden", scope: .excluding(categoryIDs: [2, 3])),
            ReportTab(name: "Nur Miete", scope: .only(categoryIDs: [4])),
        ]
        let data = try JSONEncoder().encode(tabs)
        let decoded = try JSONDecoder().decode([ReportTab].self, from: data)
        XCTAssertEqual(decoded, tabs)
    }

    func testDefaultTabShowsEverythingAndHasFreshIDs() throws {
        let first = ReportTab.makeDefault()
        let second = ReportTab.makeDefault()
        XCTAssertEqual(first.name, "Alle Kategorien")
        XCTAssertEqual(first.scope, .all)
        XCTAssertNotEqual(first.id, second.id)   // jede Instanz bekommt eine eigene ID
    }

    func testDisplaySurvivesJsonRoundTrip() throws {
        let tabs = [
            ReportTab(name: "Tabelle", scope: .all, display: .table),
            ReportTab(name: "Monatsdiagramm", scope: .only(categoryIDs: [1]), display: .monthlyChart),
            ReportTab(name: "Mehrjahresdiagramm", scope: .excluding(categoryIDs: [2]), display: .yearlyChart),
        ]
        let data = try JSONEncoder().encode(tabs)
        XCTAssertEqual(try JSONDecoder().decode([ReportTab].self, from: data), tabs)
    }

    func testLegacyTabJsonWithoutDisplayDecodesAsTable() throws {
        // Früher gespeicherte Dokumente kennen das Feld `display` nicht; sie müssen
        // unverändert laden und gelten dann als Tabelle.
        let data = try JSONEncoder().encode([ReportTab(name: "Alt", scope: .all)])
        var object = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
        object[0].removeValue(forKey: "display")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode([ReportTab].self, from: legacyData)
        XCTAssertEqual(decoded.first?.name, "Alt")
        XCTAssertEqual(decoded.first?.display, .table)
    }
}