import Foundation
import Observation
import HBCore
import HBStore

/// Verbindet alle Bausteine („Composition Root“) und teilt sie mit den Ansichten.
/// Ansichten laden ihre Daten neu, sobald sich `revision` ändert (siehe `.task(id: model.revision)`).
@Observable
final class AppModel {
    let manager: DatabaseManager
    let ledger: LedgerService
    let budgets: BudgetService
    private(set) var revision = 0

    init(manager: DatabaseManager) {
        self.manager = manager
        self.ledger = LedgerService(repository: manager.ledger, rules: manager.rules)
        self.budgets = BudgetService(budgets: manager.budgets, ledger: manager.ledger)
    }

    static func openDefault() throws -> AppModel {
        let manager = try DatabaseManager.openDefault()
        _ = try? manager.autoBackupIfNeeded()   // höchstens eins pro Tag; Fehler hier sind nicht kritisch
        return AppModel(manager: manager)
    }

    /// Nach jeder Änderung aufrufen, damit alle Ansichten neu laden.
    func didChange() { revision += 1 }
}
