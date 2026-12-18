import Foundation
import Observation
import HBCore
import HBStore

/// Verbindet alle Bausteine („Composition Root“) und teilt sie mit den Ansichten.
/// Ansichten laden ihre Daten neu, sobald sich `revision` ändert (siehe `.task(id: model.revision)`).
@Observable
final class AppModel {
    private(set) var manager: DatabaseManager
    private(set) var ledger: LedgerService
    private(set) var budgets: BudgetService
    private(set) var reportTabs: ReportTabsRepository
    private(set) var revision = 0

    init(manager: DatabaseManager) {
        self.manager = manager
        self.ledger = LedgerService(repository: manager.ledger, rules: manager.rules, budgets: manager.budgets)
        self.budgets = BudgetService(budgets: manager.budgets, ledger: manager.ledger)
        self.reportTabs = manager.reportTabs
    }

    /// Nach einem Umzug des Datenorts: auf den neuen `DatabaseManager` wechseln.
    /// Alle Ansichten laden über `.task(id: model.revision)` automatisch neu.
    func use(_ manager: DatabaseManager) {
        self.manager = manager
        self.ledger = LedgerService(repository: manager.ledger, rules: manager.rules, budgets: manager.budgets)
        self.budgets = BudgetService(budgets: manager.budgets, ledger: manager.ledger)
        self.reportTabs = manager.reportTabs
        revision += 1
    }

    static func openDefault() throws -> AppModel {
        let manager = try DatabaseManager.openDefault()
        _ = try? manager.autoBackupIfNeeded()   // höchstens eins pro Tag; Fehler hier sind nicht kritisch
        return AppModel(manager: manager)
    }

    /// Nach jeder Änderung aufrufen, damit alle Ansichten neu laden.
    func didChange() { revision += 1 }
}
