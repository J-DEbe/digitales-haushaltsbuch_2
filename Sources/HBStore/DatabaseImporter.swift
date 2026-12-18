import Foundation
import HBCore

/// Ergebnis eines Imports (`importDatabase(from:)`): Zählwerte für die Zusammenfassung nach dem Import.
public struct DatabaseImportReport {
    /// Neu übernommene Buchungen.
    public let bookingsImported: Int
    /// Übersprungene Buchungen, weil sie schon (identisch) vorhanden waren.
    public let bookingsSkipped: Int
    /// Neu angelegte Kategorien (gleichnamige vorhandene wurden wiederverwendet).
    public let categoriesAdded: Int
    /// Neu aufgenommene Stichwort-Regeln.
    public let rulesAdded: Int
    /// Neu aufgenommene Budgets (vorhandene Budgets bleiben unverändert).
    public let budgetsAdded: Int

    public init(bookingsImported: Int, bookingsSkipped: Int, categoriesAdded: Int, rulesAdded: Int, budgetsAdded: Int) {
        self.bookingsImported = bookingsImported
        self.bookingsSkipped = bookingsSkipped
        self.categoriesAdded = categoriesAdded
        self.rulesAdded = rulesAdded
        self.budgetsAdded = budgetsAdded
    }
}

/// Importiert (vereinigt) Daten aus einer anderen Datei einer Haushaltsbuch-Datenbank.
/// SQL steht – wie überall – nur in HBStore; die App ruft nur `importDatabase(from:)` auf.
extension DatabaseManager {
    /// Führt die Daten der gewählten Datei der aktuellen Datenbank zusammen.
    ///
    /// - Die gewählte Datei bleibt **unverändert**: sie wird zuerst in einen temporären Ordner kopiert
    ///   (inkl. der WAL-Nebendateien) und dort migriert. So lassen sich auch Altbestände importieren
    ///   (alte Backups, Dateien früherer App-Versionen).
    /// - Vorhandene Daten gehen nicht verloren: Kategorien werden über den Namen zugeordnet,
    ///   vorhandene Budgets und Regeln bleiben, Buchungen werden als neue Zeilen angelegt
    ///   (inkl. Papierkorb-Status und Zeitstempel).
    /// - Dubletten: Eine Buchung wird übersprungen, wenn im Ziel bereits eine identische Buchung
    ///   (Datum, Betrag, Art, Kategorie, Text, „Wer?“, Währung, Kurs, Papierkorb-Status) existiert.
    ///   Ein Mehrfach-Import desselben Files ist daher ungefährlich.
    /// - Vor dem Import entsteht automatisch ein Backup (`backups/vor-import-….sqlite`).
    public func importDatabase(from url: URL) throws -> DatabaseImportReport {
        let sourceURL = url.resolvingSymlinksInPath().standardizedFileURL
        let targetURL = databaseURL.resolvingSymlinksInPath().standardizedFileURL
        guard sourceURL != targetURL else {
            throw LedgerError.invalid("Die aktuelle Datenbank kann nicht in sich selbst importiert werden.")
        }
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            throw LedgerError.invalid("Die Datei „\(url.lastPathComponent)“ existiert nicht.")
        }
        guard Self.hasSQLiteHeader(sourceURL) else {
            throw LedgerError.invalid("Die gewählte Datei ist keine Datenbank des Haushaltsbuchs.")
        }

        // Kopie in einen temporären Ordner – das Original wird nie geöffnet oder verändert.
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("hb-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let staged = tempDirectory.appendingPathComponent("import.sqlite")
        try FileManager.default.copyItem(at: sourceURL, to: staged)
        for sidecar in ["-wal", "-shm"] where FileManager.default.fileExists(atPath: sourceURL.path + sidecar) {
            try FileManager.default.copyItem(at: URL(fileURLWithPath: sourceURL.path + sidecar),
                                             to: URL(fileURLWithPath: staged.path + sidecar))
        }

        // Gehört die Kopie überhaupt zum Haushaltsbuch? (Prüfung VOR der Migration,
        // damit fremde Dateien nicht fälschlich mit leeren Tabellen erscheinen.)
        let probe = try SQLiteDatabase(path: staged.path)
        let tables = Set(try probe.query("SELECT name FROM sqlite_master WHERE type = 'table'") { $0.text(0) })
        guard tables.contains("categories"), tables.contains("transactions") else {
            throw LedgerError.invalid("Die gewählte Datei ist keine Datenbank des Haushaltsbuchs.")
        }

        // Migration nur der Kopie – Altversionen (z. B. Schema 1/2) kommen so auf den neuesten Stand.
        let source = try DatabaseManager(databaseURL: staged)

        // Sicherheit vor der Schreibaktion: Backup der aktuellen Datenbank.
        try backup(to: backupDirectory.appendingPathComponent("vor-import-\(Self.stamp()).sqlite"))

        return try merge(from: source)
    }

    // MARK: Zusammenführung

    /// Legt Kategorien an/ordnet sie zu und überträgt Buchungen, Regeln und Budgets – alles in einer Transaktion.
    private func merge(from source: DatabaseManager) throws -> DatabaseImportReport {
        struct TargetCategory { let name: String; let type: String; let id: Int64 }
        struct BookingKey: Hashable {
            let date: String; let cents: Int; let type: String
            let categoryID: Int64; let description: String; let person: String; let trashed: Bool
            let currency: String; let ratePPM: Int
        }

        return try database.transaction {
            var categoriesAdded = 0
            var idMap: [Int64: Int64] = [:]   // Kategorie-ID in der Quelle → ID im Ziel

            // Kategorien: exakt oder ignoriert die Groß-/Kleinschreibung wiederverwenden, sonst anlegen.
            var targets: [TargetCategory] = try database.query("SELECT id, name, type FROM categories") {
                TargetCategory(name: $0.text(1), type: $0.text(2), id: $0.int(0))
            }
            let sourceCategories = try source.database.query(
                "SELECT id, name, type, is_active, color, icon FROM categories ORDER BY id") {
                (id: $0.int(0), name: $0.text(1), type: $0.text(2), active: $0.int(3), color: $0.text(4), icon: $0.text(5))
            }
            for category in sourceCategories {
                if let match = targets.first(where: { $0.name == category.name && $0.type == category.type })
                    ?? targets.first(where: { $0.type == category.type
                                                && $0.name.caseInsensitiveCompare(category.name) == .orderedSame }) {
                    idMap[category.id] = match.id
                    continue
                }
                let color = category.color.isEmpty ? nil : category.color
                let icon = category.icon.isEmpty ? nil : category.icon
                try database.run("INSERT INTO categories(name, type, color, icon, is_active) VALUES(?, ?, ?, ?, ?)",
                                 [category.name, category.type, color, icon, category.active])
                let newID = database.lastInsertRowID
                idMap[category.id] = newID
                targets.append(TargetCategory(name: category.name, type: category.type, id: newID))
                categoriesAdded += 1
            }

            // Buchungen: vorhandene Einträge als Schlüsselset merken, gleiche Zeilen überspringen.
            var keys = Set<BookingKey>()
            let targetBookings = try database.query("""
                SELECT date, amount_cents, type, category_id, description, person, currency, rate_ppm, deleted_at
                FROM transactions
                """) {
                BookingKey(date: $0.text(0), cents: Int($0.int(1)), type: $0.text(2), categoryID: $0.int(3),
                           description: $0.text(4), person: $0.text(5), trashed: !$0.text(8).isEmpty,
                           currency: $0.text(6), ratePPM: Int($0.int(7)))
            }
            keys.formUnion(targetBookings)

            let sourceBookings = try source.database.query("""
                SELECT date, amount_cents, type, category_id, description, person, currency, rate_ppm,
                       created_at, updated_at, deleted_at
                FROM transactions ORDER BY id
                """) {
                (date: $0.text(0), cents: Int($0.int(1)), type: $0.text(2), categoryID: $0.int(3),
                 description: $0.text(4), person: $0.text(5), currency: $0.text(6), ratePPM: Int($0.int(7)),
                 created: $0.text(8), updated: $0.text(9),
                 trashed: !$0.text(10).isEmpty, deletedAt: $0.text(10).isEmpty ? nil : $0.text(10))
            }
            var bookingsImported = 0, bookingsSkipped = 0
            for booking in sourceBookings {
                guard let categoryID = idMap[booking.categoryID] else { bookingsSkipped += 1; continue }
                let key = BookingKey(date: booking.date, cents: booking.cents, type: booking.type,
                                     categoryID: categoryID, description: booking.description,
                                     person: booking.person, trashed: booking.trashed,
                                     currency: booking.currency, ratePPM: booking.ratePPM)
                guard !keys.contains(key) else { bookingsSkipped += 1; continue }
                try database.run("""
                    INSERT INTO transactions(date, amount_cents, type, category_id, description, person,
                                             currency, rate_ppm, created_at, updated_at, deleted_at)
                    VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [key.date, key.cents, key.type, categoryID, key.description, key.person,
                          key.currency, key.ratePPM, booking.created, booking.updated, booking.deletedAt])
                keys.insert(key)
                bookingsImported += 1
            }

            // Stichwort-Regeln: vorhandene (keyword, category) werden übersprungen.
            var rulesAdded = 0
            let sourceRules = try source.database.query("SELECT keyword, category_id FROM category_rules ORDER BY id") {
                (keyword: $0.text(0), categoryID: $0.int(1))
            }
            for rule in sourceRules {
                guard let categoryID = idMap[rule.categoryID] else { continue }
                rulesAdded += try database.run("INSERT OR IGNORE INTO category_rules(keyword, category_id) VALUES(?, ?)",
                                               [rule.keyword, categoryID])
            }

            // Budgets: vorhandene (Kategorie, Monat) bleiben, fehlende werden ergänzt.
            var budgetsAdded = 0
            let sourceBudgets = try source.database.query("SELECT category_id, year, month, amount_cents FROM budgets") {
                (categoryID: $0.int(0), year: Int($0.int(1)), month: Int($0.int(2)), cents: Int($0.int(3)))
            }
            for budget in sourceBudgets {
                guard let categoryID = idMap[budget.categoryID] else { continue }
                budgetsAdded += try database.run("""
                    INSERT OR IGNORE INTO budgets(category_id, year, month, amount_cents) VALUES(?, ?, ?, ?)
                    """, [categoryID, budget.year, budget.month, budget.cents])
            }

            // Übertrags-Regeln: vorhandene (Kategorie, Jahr) im Ziel bleiben, fehlende werden ergänzt.
            let sourcePolicies = try source.database.query("""
                SELECT category_id, year, carry_unused, carry_overspend, warn_on_overspend FROM budget_policies
                """) {
                (categoryID: $0.int(0), year: Int($0.int(1)), carryUnused: $0.int(2), carryOverspend: $0.int(3), warn: $0.int(4))
            }
            for policy in sourcePolicies {
                guard let categoryID = idMap[policy.categoryID] else { continue }
                try database.run("""
                    INSERT OR IGNORE INTO budget_policies(category_id, year, carry_unused, carry_overspend, warn_on_overspend)
                    VALUES(?, ?, ?, ?, ?)
                    """, [categoryID, policy.year, policy.carryUnused, policy.carryOverspend, policy.warn])
            }

            return DatabaseImportReport(bookingsImported: bookingsImported, bookingsSkipped: bookingsSkipped,
                                        categoriesAdded: categoriesAdded, rulesAdded: rulesAdded, budgetsAdded: budgetsAdded)
        }
    }

    // MARK: Hilfsfunktionen

    /// true, wenn die Datei mit der SQLite-Magie („SQLite format 3\0“) beginnt.
    private static func hasSQLiteHeader(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let header = try? handle.read(upToCount: 16)
        return header == Data("SQLite format 3\u{00}".utf8)
    }
}