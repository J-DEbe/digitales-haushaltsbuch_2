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
}
