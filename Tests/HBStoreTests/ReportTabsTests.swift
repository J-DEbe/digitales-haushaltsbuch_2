import XCTest
import HBCore
@testable import HBStore

/// Speicherung der Report-Tabs in der settings-Tabelle: Round-Trip, Ersetzen der
/// Liste, Beständigkeit über eine Datenbank-Neuöffnung und Reset.
final class ReportTabsTests: StoreTestCase {
    func testLoadWithoutSavedTabsIsEmpty() throws {
        XCTAssertTrue(try manager.reportTabs.loadTabs().isEmpty)
    }

    func testSaveAndLoadRoundTrip() throws {
        let tabs = [
            ReportTab(name: "Übersicht", scope: .all),
            ReportTab(name: "Spenden", scope: .excluding(categoryIDs: [7, 8])),
            ReportTab(name: "Nur Miete", scope: .only(categoryIDs: [9])),
        ]
        try manager.reportTabs.saveTabs(tabs)
        XCTAssertEqual(try manager.reportTabs.loadTabs(), tabs)
    }

    func testSavingReplacesTheWholeList() throws {
        try manager.reportTabs.saveTabs([ReportTab(name: "A", scope: .all)])
        let replacement = [ReportTab(name: "B", scope: .only(categoryIDs: [1])), ReportTab(name: "C", scope: .all)]
        try manager.reportTabs.saveTabs(replacement)
        XCTAssertEqual(try manager.reportTabs.loadTabs(), replacement)
    }

    func testTabsStayWithTheDatabaseFile() throws {
        // Neu geöffnet (z. B. nach App-Neustart oder Datenort-Umzug): die Tabs ziehen mit.
        let saved = [ReportTab(name: "Sparen", scope: .only(categoryIDs: [3]))]
        try manager.reportTabs.saveTabs(saved)
        let reopened = try DatabaseManager(databaseURL: databaseURL)
        XCTAssertEqual(try reopened.reportTabs.loadTabs(), saved)
    }

    func testResetEverythingClearsTheTabs() throws {
        try manager.reportTabs.saveTabs([ReportTab(name: "A", scope: .all)])
        try manager.resetEverything(backupTo: directory)
        XCTAssertTrue(try manager.reportTabs.loadTabs().isEmpty)
    }
}