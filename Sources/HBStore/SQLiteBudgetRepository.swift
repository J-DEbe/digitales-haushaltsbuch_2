import Foundation
import HBCore

final class SQLiteBudgetRepository: BudgetRepository {
    private let db: SQLiteDatabase

    init(_ db: SQLiteDatabase) { self.db = db }

    func budgets(year: Int) throws -> [BudgetEntry] {
        try db.query("SELECT category_id, month, amount_cents FROM budgets WHERE year = ?", [year]) { row in
            BudgetEntry(categoryID: row.int(0), month: Int(row.int(1)), cents: Int(row.int(2)))
        }
    }

    func saveBudgets(year: Int, monthlyCentsByCategory: [Int64: [Int]]) throws {
        try db.transaction {
            for (categoryID, months) in monthlyCentsByCategory {
                for (index, cents) in months.enumerated() {
                    try db.run("""
                        INSERT OR REPLACE INTO budgets(category_id, year, month, amount_cents)
                        VALUES(?, ?, ?, ?)
                        """, [categoryID, year, index + 1, cents])
                }
            }
        }
    }

    func reassignBudgets(from sourceID: Int64, to targetID: Int64) throws {
        try db.transaction {
            // Monatsbudgets der Quelle auf die der Ziel-Kategorie addieren (gleichzeitige
            // Monate zusammengezählt – nichts geht verloren); danach ist die Quelle leer.
            try db.run("""
                INSERT INTO budgets(category_id, year, month, amount_cents)
                SELECT ?, year, month, amount_cents FROM budgets WHERE category_id = ?
                ON CONFLICT(category_id, year, month)
                DO UPDATE SET amount_cents = amount_cents + excluded.amount_cents
                """, [targetID, sourceID])
            try db.run("DELETE FROM budgets WHERE category_id = ?", [sourceID])
            // Übertrags-Regeln wandern mit – nur wenn die Ziel-Kategorie für das Jahr
            // keine eigenen hat (OR IGNORE überspringt bestehende Ziel-Zeilen).
            try db.run("""
                INSERT OR IGNORE INTO budget_policies(category_id, year, carry_unused, carry_overspend, warn_on_overspend)
                SELECT ?, year, carry_unused, carry_overspend, warn_on_overspend FROM budget_policies WHERE category_id = ?
                """, [targetID, sourceID])
            try db.run("DELETE FROM budget_policies WHERE category_id = ?", [sourceID])
        }
    }

    func years() throws -> [Int] {
        try db.query("SELECT DISTINCT year FROM budgets ORDER BY year DESC", []) { Int($0.int(0)) }
    }

    func deleteBudgets(categoryID: Int64, year: Int) throws {
        try db.run("DELETE FROM budgets WHERE category_id = ? AND year = ?", [categoryID, year])
    }

    func policies(year: Int) throws -> [BudgetPolicyEntry] {
        try db.query("""
            SELECT category_id, carry_unused, carry_overspend, warn_on_overspend
            FROM budget_policies WHERE year = ?
            """, [year]) { row in
            BudgetPolicyEntry(categoryID: row.int(0), year: year,
                              policy: BudgetPolicy(carryUnused: row.int(1) == 1,
                                                   carryOverspend: row.int(2) == 1,
                                                   warnOnOverspend: row.int(3) == 1))
        }
    }

    func savePolicy(categoryID: Int64, year: Int, policy: BudgetPolicy) throws {
        try db.run("""
            INSERT OR REPLACE INTO budget_policies(category_id, year, carry_unused, carry_overspend, warn_on_overspend)
            VALUES(?, ?, ?, ?, ?)
            """, [categoryID, year, policy.carryUnused ? 1 : 0, policy.carryOverspend ? 1 : 0,
                  policy.warnOnOverspend ? 1 : 0])
    }

    func deletePolicy(categoryID: Int64, year: Int) throws {
        try db.run("DELETE FROM budget_policies WHERE category_id = ? AND year = ?", [categoryID, year])
    }
}
