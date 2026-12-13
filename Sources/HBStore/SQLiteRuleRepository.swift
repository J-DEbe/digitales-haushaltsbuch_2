import Foundation
import HBCore

final class SQLiteRuleRepository: RuleRepository {
    private let db: SQLiteDatabase

    init(_ db: SQLiteDatabase) { self.db = db }

    func rules(kind: Kind?) throws -> [KeywordRule] {
        try db.query("""
            SELECT r.id, r.keyword, r.category_id, c.name, c.type, c.is_active
            FROM category_rules r JOIN categories c ON c.id = r.category_id
            WHERE c.type = COALESCE(?, c.type)
            ORDER BY c.name COLLATE NOCASE, r.keyword
            """, [kind?.rawValue]) { row in
            KeywordRule(id: row.int(0), keyword: row.text(1), categoryID: row.int(2), categoryName: row.text(3),
                        kind: Kind(rawValue: row.text(4)) ?? .expense, categoryIsActive: row.int(5) == 1)
        }
    }

    func addRule(keyword: String, categoryID: Int64) throws {
        try db.run("INSERT OR IGNORE INTO category_rules(keyword, category_id) VALUES(?, ?)", [keyword, categoryID])
    }

    func deleteRule(id: Int64) throws {
        try db.run("DELETE FROM category_rules WHERE id = ?", [id])
    }
}
