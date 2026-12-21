import Foundation
import HBCore

/// SQLite-Umsetzung von `LedgerRepository`. Enthält nur SQL, keine Fachregeln.
/// Alle Statistiken lesen die View `v_effective`, nie die Rohtabelle (siehe Docs/DATABASE.md).
final class SQLiteLedgerRepository: LedgerRepository {
    private let db: SQLiteDatabase

    init(_ db: SQLiteDatabase) { self.db = db }

    private static func timestamp() -> String { ISO8601DateFormatter().string(from: Date()) }

    // MARK: Kategorien

    func categories(includeInactive: Bool) throws -> [BookingCategory] {
        try db.query("""
            SELECT id, name, is_active FROM categories
            WHERE (is_active = 1 OR ? = 1)
            ORDER BY name COLLATE NOCASE
            """, [includeInactive ? 1 : 0]) { row in
            BookingCategory(id: row.int(0), name: row.text(1), isActive: row.int(2) == 1)
        }
    }

    func insertCategory(name: String) throws -> BookingCategory {
        try db.run("INSERT INTO categories(name) VALUES(?)", [name])
        return BookingCategory(id: db.lastInsertRowID, name: name, isActive: true)
    }

    func usedKindsByCategory() throws -> [Int64: Set<Kind>] {
        var result: [Int64: Set<Kind>] = [:]
        _ = try db.query("""
            SELECT DISTINCT category_id, type FROM v_effective
            """, []) { row in
            let kind = Kind(rawValue: row.text(1)) ?? .expense
            result[row.int(0), default: []].insert(kind)
        }
        return result
    }

    func renameCategory(id: Int64, name: String) throws {
        let changed = try db.run("UPDATE categories SET name = ? WHERE id = ?", [name, id])
        if changed == 0 { throw LedgerError.invalid("Kategorie nicht gefunden.") }
    }

    func setCategoryActive(id: Int64, isActive: Bool) throws {
        try db.run("UPDATE categories SET is_active = ? WHERE id = ?", [isActive ? 1 : 0, id])
    }

    func deleteCategory(id: Int64) throws {
        // Schutz kommt aus der Datenbank: Trigger „Kategorie wird noch verwendet“ (Buchungen/Budgets),
        // Fremdschlüssel (RESTRICT) und ON DELETE CASCADE für die Stichwort-Regeln.
        let changed = try db.run("DELETE FROM categories WHERE id = ?", [id])
        if changed == 0 { throw LedgerError.invalid("Kategorie nicht gefunden.") }
    }

    func reassignBookings(from sourceID: Int64, to targetID: Int64) throws {
        // Auch Buchungen im Papierkorb wechseln die Kategorie; der Trigger prüft,
        // dass die Zielkategorie existiert. Die Art der Buchungen bleibt unverändert.
        try db.run("UPDATE transactions SET category_id = ?, updated_at = ? WHERE category_id = ?",
                   [targetID, Self.timestamp(), sourceID])
    }

    // MARK: Buchungen

    private static func booking(from row: Row) throws -> Booking {
        guard let date = CalendarDate(iso: row.text(1)) else {
            throw LedgerError.database("Ungültiges Datum in der Datenbank: \(row.text(1))")
        }
        return Booking(id: row.int(0), date: date, amountCents: Int(row.int(2)),
                       kind: Kind(rawValue: row.text(3)) ?? .expense,
                       categoryID: row.int(4), categoryName: row.text(5), description: row.text(6),
                       person: row.text(7), currency: Currency(code: row.text(8)),
                       rate: ExchangeRate(ppm: Int(row.int(9))))
    }

    func bookings(in range: DateRange?, kind: Kind?, categoryID: Int64?) throws -> [Booking] {
        let range = range ?? .all
        return try db.query("""
            SELECT t.id, t.date, t.amount_cents, t.type, t.category_id, c.name, t.description, t.person, t.currency, t.rate_ppm
            FROM transactions t JOIN categories c ON c.id = t.category_id
            WHERE t.deleted_at IS NULL AND t.date >= ? AND t.date < ? AND t.type = COALESCE(?, t.type)
              AND t.category_id = COALESCE(?, t.category_id)
            ORDER BY t.date DESC, t.id DESC
            """, [range.start.iso, range.end.iso, kind?.rawValue, categoryID], Self.booking(from:))
    }

    func trashedBookings() throws -> [Booking] {
        try db.query("""
            SELECT t.id, t.date, t.amount_cents, t.type, t.category_id, c.name, t.description, t.person, t.currency, t.rate_ppm
            FROM transactions t JOIN categories c ON c.id = t.category_id
            WHERE t.deleted_at IS NOT NULL
            ORDER BY t.deleted_at DESC, t.id DESC
            """, [], Self.booking(from:))
    }

    func booking(id: Int64) throws -> Booking? {
        try db.query("""
            SELECT t.id, t.date, t.amount_cents, t.type, t.category_id, c.name, t.description, t.person, t.currency, t.rate_ppm
            FROM transactions t JOIN categories c ON c.id = t.category_id
            WHERE t.id = ?
            """, [id], Self.booking(from:)).first
    }

    func insertBooking(_ draft: BookingDraft) throws -> Int64 {
        let now = Self.timestamp()
        try db.run("""
            INSERT INTO transactions(date, amount_cents, type, category_id, description, person, currency, rate_ppm,
                                     created_at, updated_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [draft.date.iso, draft.amountCents, draft.kind.rawValue, draft.categoryID, draft.description, draft.person,
                  draft.currency.code, draft.rate?.ppm ?? ExchangeRate.unit.ppm, now, now])
        return db.lastInsertRowID
    }

    func updateBooking(_ draft: BookingDraft) throws {
        guard let id = draft.id else { throw LedgerError.invalid("Buchung hat keine ID.") }
        let changed = try db.run("""
            UPDATE transactions
            SET date = ?, amount_cents = ?, type = ?, category_id = ?, description = ?, person = ?,
                currency = ?, rate_ppm = ?, updated_at = ?
            WHERE id = ?
            """, [draft.date.iso, draft.amountCents, draft.kind.rawValue, draft.categoryID, draft.description, draft.person,
                  draft.currency.code, draft.rate?.ppm ?? ExchangeRate.unit.ppm, Self.timestamp(), id])
        if changed == 0 { throw LedgerError.invalid("Buchung nicht gefunden.") }
    }

    func moveToTrash(id: Int64) throws {
        let now = Self.timestamp()
        try db.run("UPDATE transactions SET deleted_at = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL", [now, now, id])
    }

    func restoreFromTrash(id: Int64) throws {
        try db.run("UPDATE transactions SET deleted_at = NULL, updated_at = ? WHERE id = ?", [Self.timestamp(), id])
    }

    // MARK: Statistik (immer über v_effective)

    func years() throws -> [Int] {
        try db.query("SELECT DISTINCT CAST(substr(date, 1, 4) AS INTEGER) FROM v_effective ORDER BY 1 DESC") { Int($0.int(0)) }
    }

    func totals(in range: DateRange?, kind: Kind?, categoryID: Int64?) throws -> Totals {
        let range = range ?? .all
        let rows: [(String, Int)] = try db.query("""
            SELECT type, COALESCE(SUM(effective_cents), 0) FROM v_effective
            WHERE date >= ? AND date < ? AND type = COALESCE(?, type) AND category_id = COALESCE(?, category_id)
            GROUP BY type
            """, [range.start.iso, range.end.iso, kind?.rawValue, categoryID]) { ($0.text(0), Int($0.int(1))) }
        var totals = Totals()
        for (type, cents) in rows {
            if type == Kind.income.rawValue { totals.income = cents } else { totals.expense = cents }
        }
        return totals
    }

    func monthlySums(year: Int) throws -> [MonthlySum] {
        let range = DateRange.year(year)
        return try db.query("""
            SELECT category_id, type, CAST(substr(date, 6, 2) AS INTEGER) AS m, SUM(effective_cents)
            FROM v_effective
            WHERE date >= ? AND date < ?
            GROUP BY category_id, type, m
            """, [range.start.iso, range.end.iso]) { row in
            MonthlySum(categoryID: row.int(0), kind: Kind(rawValue: row.text(1)) ?? .expense,
                       month: Int(row.int(2)), cents: Int(row.int(3)))
        }
    }

    func knownPersons() throws -> [String] {
        try db.query("""
            SELECT person FROM transactions
            WHERE deleted_at IS NULL AND person <> ''
            GROUP BY person
            ORDER BY COUNT(*) DESC, person COLLATE NOCASE
            """, []) { $0.text(0) }
    }

    func lastUsedRate(for currency: Currency) throws -> ExchangeRate? {
        try db.query("""
            SELECT rate_ppm FROM transactions
            WHERE currency = ? AND deleted_at IS NULL
            ORDER BY date DESC, id DESC
            LIMIT 1
            """, [currency.code]) { ExchangeRate(ppm: Int($0.int(0))) }.first
    }
}
