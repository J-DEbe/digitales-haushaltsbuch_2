import Foundation
import HBCore

struct Migration {
    let version: Int
    let name: String
    let sql: String
}

/// Das Datenbankschema als nummerierte Schritte. Regeln:
///  - Neue Funktion = neuer Eintrag am Ende von `all`. Bestehende Einträge nie ändern.
///  - Jeder Schritt läuft in einer Transaktion: er gelingt ganz oder gar nicht.
///  - Vor dem Update einer bestehenden Datenbank wird automatisch ein Backup angelegt.
///  - Das SQL steht in Docs/DATABASE.md erklärt; Tools/verify_sql.py prüft es gegen echtes SQLite.
///
/// Hinweis zu den Startdaten: Frühe Versionen legten bei einer leeren Datenbank 13
/// Standardkategorien (v1) und 22 Stichwort-Regeln (v2) an. Diese INSERT-Blöcke wurden
/// entfernt – eine neue Datenbank startet leer, Kategorien kommen vom Nutzer oder aus dem
/// Import. Bestehende Datenbanken sind davon unberührt: v1/v2 laufen nie erneut, und die
/// alten Seeds waren ohnehin nur für leere Tabellen gedacht (WHERE NOT EXISTS / JOIN).
enum Migrations {
    static let all: [Migration] = [
        Migration(version: 1, name: "Basisschema", sql: v1),
        Migration(version: 2, name: "Kategorisierungsregeln", sql: v2),
        Migration(version: 3, name: "Gehärtetes Buchungsschema, Papierkorb, View v_effective", sql: v3),
        Migration(version: 4, name: "Budgets", sql: v4),
        Migration(version: 5, name: "Person je Buchung („Wer?“)", sql: v5),
        Migration(version: 6, name: "Fremdwährungen mit Wechselkurs je Buchung", sql: v6),
        Migration(version: 7, name: "Übertrags-Regeln je Budget", sql: v7),
        Migration(version: 8, name: "Kategorien art-neutral (kein type, Name global eindeutig)", sql: v8),
    ]

    static let v1 = """
    CREATE TABLE IF NOT EXISTS categories(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL CHECK(type IN ('income','expense')),
        color TEXT, icon TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK(is_active IN (0,1)),
        UNIQUE(name, type));
    CREATE TABLE IF NOT EXISTS transactions(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        amount_cents INTEGER NOT NULL CHECK(amount_cents > 0),
        type TEXT NOT NULL CHECK(type IN ('income','expense')),
        category_id INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
        FOREIGN KEY(category_id) REFERENCES categories(id) ON DELETE RESTRICT);
    CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT NOT NULL);
    CREATE INDEX IF NOT EXISTS idx_transactions_date ON transactions(date);
    CREATE INDEX IF NOT EXISTS idx_transactions_category ON transactions(category_id);
    INSERT OR IGNORE INTO settings(key, value) VALUES('currency', 'EUR');
    INSERT OR IGNORE INTO settings(key, value) VALUES('fiscal_year_start_month', '1');
    """

    static let v2 = """
    CREATE TABLE IF NOT EXISTS category_rules(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        keyword TEXT NOT NULL,
        category_id INTEGER NOT NULL REFERENCES categories(id) ON DELETE CASCADE,
        UNIQUE(keyword, category_id));
    """

    /// Härtung: Die Datenbank schützt sich selbst, auch wenn ein anderes Programm hineinschreibt.
    /// Baut die Tabelle `transactions` neu auf (SQLite kann Regeln nachträglich nicht ändern).
    static let v3 = """
    CREATE UNIQUE INDEX IF NOT EXISTS idx_categories_id_type ON categories(id, type);
    CREATE TABLE transactions_new(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL
            CHECK(date GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND date(date) IS date),
        amount_cents INTEGER NOT NULL CHECK(amount_cents > 0),
        type TEXT NOT NULL CHECK(type IN ('income','expense')),
        category_id INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        FOREIGN KEY(category_id, type) REFERENCES categories(id, type) ON DELETE RESTRICT);
    INSERT INTO transactions_new(id, date, amount_cents, type, category_id, description, created_at, updated_at)
        SELECT id, date, amount_cents, type, category_id, description, created_at, updated_at FROM transactions;
    DROP TABLE transactions;
    ALTER TABLE transactions_new RENAME TO transactions;
    CREATE INDEX idx_transactions_report ON transactions(date, category_id, type, amount_cents, deleted_at);
    CREATE INDEX idx_transactions_category ON transactions(category_id);

    CREATE TRIGGER trg_transactions_insert BEFORE INSERT ON transactions
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie existiert nicht oder passt nicht zur Buchungsart')
        WHERE NOT EXISTS (SELECT 1 FROM categories WHERE id = NEW.category_id AND type = NEW.type);
    END;
    CREATE TRIGGER trg_transactions_update BEFORE UPDATE OF category_id, type ON transactions
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie existiert nicht oder passt nicht zur Buchungsart')
        WHERE NOT EXISTS (SELECT 1 FROM categories WHERE id = NEW.category_id AND type = NEW.type);
    END;
    CREATE TRIGGER trg_categories_delete BEFORE DELETE ON categories
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie wird noch verwendet')
        WHERE EXISTS (SELECT 1 FROM transactions WHERE category_id = OLD.id);
    END;
    CREATE TRIGGER trg_categories_type BEFORE UPDATE OF type ON categories WHEN NEW.type <> OLD.type
    BEGIN
        SELECT RAISE(ABORT, 'Die Art einer verwendeten Kategorie kann nicht geändert werden')
        WHERE EXISTS (SELECT 1 FROM transactions WHERE category_id = OLD.id);
    END;

    CREATE VIEW v_effective AS
    SELECT id, date, type, category_id, amount_cents AS effective_cents
    FROM transactions
    WHERE deleted_at IS NULL;
    """

    static let v4 = """
    CREATE TABLE budgets(
        category_id INTEGER NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
        year INTEGER NOT NULL CHECK(year BETWEEN 1900 AND 9999),
        month INTEGER NOT NULL CHECK(month BETWEEN 1 AND 12),
        amount_cents INTEGER NOT NULL CHECK(amount_cents >= 0),
        PRIMARY KEY(category_id, year, month)) WITHOUT ROWID;
    DROP TRIGGER trg_categories_delete;
    CREATE TRIGGER trg_categories_delete BEFORE DELETE ON categories
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie wird noch verwendet')
        WHERE EXISTS (SELECT 1 FROM transactions WHERE category_id = OLD.id)
           OR EXISTS (SELECT 1 FROM budgets WHERE category_id = OLD.id);
    END;
    """

    /// Wer hat die Ausgabe getätigt? Optionales Freitext-Feld; alter Daten bleibt leer ('').
    static let v5 = """
    ALTER TABLE transactions ADD COLUMN person TEXT NOT NULL DEFAULT '';
    """

    /// Fremdwährungen: Jede Buchung kann in einer anderen Währung erfasst werden. Der Betrag
    /// (`amount_cents`) ist dann in dieser Währung; `rate_ppm` speichert den Wechselkurs als
    /// Schnappschuss (Euro je 1 Einheit × 1 000 000, s. HBCore `ExchangeRate`). Bestehende
    /// Buchungen sind EUR mit Einheitskurs – ihre Effectiv-Beträge bleiben unverändert.
    /// Die View `v_effective` rechnet alle Beträge in Euro um, damit Statistiken unverändert
    /// in Euro lesen (Docs/DATABASE.md).
    static let v6 = """
    ALTER TABLE transactions ADD COLUMN currency TEXT NOT NULL DEFAULT 'EUR'
        CHECK(currency GLOB '[A-Z][A-Z][A-Z]');
    ALTER TABLE transactions ADD COLUMN rate_ppm INTEGER NOT NULL DEFAULT 1000000
        CHECK(rate_ppm BETWEEN 1 AND 100000000);
    DROP VIEW v_effective;
    CREATE VIEW v_effective AS
    SELECT id, date, type, category_id,
           CAST((amount_cents * rate_ppm + 500000) / 1000000 AS INTEGER) AS effective_cents
    FROM transactions
    WHERE deleted_at IS NULL;
    """

    /// Übertrags-Regeln je Budget (Kategorie + Jahr): Was ein Monat übrig lässt oder zu viel
    /// ausgibt, darf automatisch in den Folgemonat übergehen – und ob eine Überziehung warnt.
    /// Fehlende Zeilen bedeuten „Standard-Regeln“ (alles an, siehe HBCore `BudgetPolicy`).
    static let v7 = """
    CREATE TABLE budget_policies(
        category_id INTEGER NOT NULL REFERENCES categories(id) ON DELETE RESTRICT,
        year INTEGER NOT NULL CHECK(year BETWEEN 1900 AND 9999),
        carry_unused INTEGER NOT NULL DEFAULT 1 CHECK(carry_unused IN (0, 1)),
        carry_overspend INTEGER NOT NULL DEFAULT 1 CHECK(carry_overspend IN (0, 1)),
        warn_on_overspend INTEGER NOT NULL DEFAULT 1 CHECK(warn_on_overspend IN (0, 1)),
        PRIMARY KEY(category_id, year)) WITHOUT ROWID;
    DROP TRIGGER trg_categories_delete;
    CREATE TRIGGER trg_categories_delete BEFORE DELETE ON categories
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie wird noch verwendet')
        WHERE EXISTS (SELECT 1 FROM transactions WHERE category_id = OLD.id)
           OR EXISTS (SELECT 1 FROM budgets WHERE category_id = OLD.id)
           OR EXISTS (SELECT 1 FROM budget_policies WHERE category_id = OLD.id);
    END;
    """

    /// Kategorien werden art-neutral: Die Spalte `type` entfällt, der Name ist nun
    /// global eindeutig (Groß-/Kleinschreibung egal) – dieselbe Kategorie kann
    /// Einnahmen und Ausgaben enthalten. Bestehende gleichnamige Kategorien
    /// (Einnahme- und Ausgabe-Variante) werden auf die niedrigste ID zusammengelegt:
    /// Buchungen wechseln dorthin, Budgets werden addiert, Übertrags-Regeln und
    /// Stichwort-Regeln wandern mit (Dubletten werden ignoriert).
    /// `transactions` bekommt den Fremdschlüssel nur noch auf `category_id`;
    /// die Trigger prüfen nur noch die Existenz der Kategorie.
    static let v8 = """
    DROP TRIGGER IF EXISTS trg_transactions_insert;
    DROP TRIGGER IF EXISTS trg_transactions_update;
    CREATE TEMP TABLE category_remap AS
        SELECT id AS old_id,
               (SELECT MIN(c2.id) FROM categories c2 WHERE c2.name = c.name COLLATE NOCASE) AS new_id
        FROM categories c;
    UPDATE transactions SET category_id = (
        SELECT new_id FROM category_remap WHERE old_id = transactions.category_id)
        WHERE EXISTS (SELECT 1 FROM category_remap WHERE old_id = transactions.category_id);
    INSERT INTO budgets(category_id, year, month, amount_cents)
        SELECT r.new_id, b.year, b.month, b.amount_cents FROM budgets b
        JOIN category_remap r ON r.old_id = b.category_id WHERE r.old_id <> r.new_id
        ON CONFLICT(category_id, year, month)
        DO UPDATE SET amount_cents = amount_cents + excluded.amount_cents;
    DELETE FROM budgets WHERE category_id IN
        (SELECT old_id FROM category_remap WHERE old_id <> new_id);
    INSERT OR IGNORE INTO budget_policies(category_id, year, carry_unused, carry_overspend, warn_on_overspend)
        SELECT r.new_id, p.year, p.carry_unused, p.carry_overspend, p.warn_on_overspend
        FROM budget_policies p JOIN category_remap r ON r.old_id = p.category_id
        WHERE r.old_id <> r.new_id;
    DELETE FROM budget_policies WHERE category_id IN
        (SELECT old_id FROM category_remap WHERE old_id <> new_id);
    INSERT OR IGNORE INTO category_rules(keyword, category_id)
        SELECT r.keyword, m.new_id FROM category_rules r
        JOIN category_remap m ON m.old_id = r.category_id WHERE m.old_id <> m.new_id;
    DELETE FROM category_rules WHERE category_id IN
        (SELECT old_id FROM category_remap WHERE old_id <> new_id);
    DROP TABLE category_remap;

    CREATE TABLE categories_new(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        color TEXT, icon TEXT,
        is_active INTEGER NOT NULL DEFAULT 1 CHECK(is_active IN (0,1)),
        UNIQUE(name COLLATE NOCASE));
    INSERT INTO categories_new(id, name, color, icon, is_active)
        SELECT id, name, color, icon, is_active FROM categories
        WHERE id IN (SELECT MIN(id) FROM categories GROUP BY name COLLATE NOCASE)
        ORDER BY id;
    DROP INDEX IF EXISTS idx_categories_id_type;
    DROP TRIGGER trg_categories_type;
    DROP TABLE categories;
    ALTER TABLE categories_new RENAME TO categories;

    CREATE TABLE transactions_new(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL
            CHECK(date GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' AND date(date) IS date),
        amount_cents INTEGER NOT NULL CHECK(amount_cents > 0),
        type TEXT NOT NULL CHECK(type IN ('income','expense')),
        category_id INTEGER NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        person TEXT NOT NULL DEFAULT '',
        currency TEXT NOT NULL DEFAULT 'EUR'
            CHECK(currency GLOB '[A-Z][A-Z][A-Z]'),
        rate_ppm INTEGER NOT NULL DEFAULT 1000000
            CHECK(rate_ppm BETWEEN 1 AND 100000000),
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        FOREIGN KEY(category_id) REFERENCES categories(id) ON DELETE RESTRICT);
    INSERT INTO transactions_new(id, date, amount_cents, type, category_id, description, person, currency,
                                  rate_ppm, created_at, updated_at, deleted_at)
        SELECT id, date, amount_cents, type, category_id, description, person, currency,
               rate_ppm, created_at, updated_at, deleted_at FROM transactions;
    DROP TABLE transactions;
    ALTER TABLE transactions_new RENAME TO transactions;
    CREATE INDEX idx_transactions_report ON transactions(date, category_id, type, amount_cents, deleted_at);
    CREATE INDEX idx_transactions_category ON transactions(category_id);

    CREATE TRIGGER trg_transactions_insert BEFORE INSERT ON transactions
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie existiert nicht')
        WHERE NOT EXISTS (SELECT 1 FROM categories WHERE id = NEW.category_id);
    END;
    CREATE TRIGGER trg_transactions_update BEFORE UPDATE OF category_id ON transactions
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie existiert nicht')
        WHERE NOT EXISTS (SELECT 1 FROM categories WHERE id = NEW.category_id);
    END;
    CREATE TRIGGER trg_categories_delete BEFORE DELETE ON categories
    BEGIN
        SELECT RAISE(ABORT, 'Kategorie wird noch verwendet')
        WHERE EXISTS (SELECT 1 FROM transactions WHERE category_id = OLD.id)
           OR EXISTS (SELECT 1 FROM budgets WHERE category_id = OLD.id)
           OR EXISTS (SELECT 1 FROM budget_policies WHERE category_id = OLD.id);
    END;
    """
}

extension SQLiteDatabase {
    /// Wendet alle fehlenden Migrationen der Reihe nach an.
    /// `beforeUpgrade` läuft genau dann, wenn eine bereits benutzte Datenbank geändert wird (→ Backup).
    func migrate(beforeUpgrade: () throws -> Void) throws {
        try exec("CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)")
        let done = Set(try query("SELECT version FROM schema_migrations") { Int($0.int(0)) })
        let pending = Migrations.all.filter { !done.contains($0.version) }.sorted { $0.version < $1.version }
        guard !pending.isEmpty else { return }
        if !done.isEmpty { try beforeUpgrade() }

        // Für den Tabellenumbau müssen Fremdschlüsselprüfungen kurz aus sein (gilt nur außerhalb einer Transaktion).
        try exec("PRAGMA foreign_keys = OFF")
        defer { _ = try? exec("PRAGMA foreign_keys = ON") }
        for migration in pending {
            try transaction {
                try exec(migration.sql)
                try run("INSERT INTO schema_migrations(version, applied_at) VALUES(?, datetime('now'))", [migration.version])
            }
        }
        let violations = try query("PRAGMA foreign_key_check") { $0.text(0) }
        if !violations.isEmpty {
            throw LedgerError.database("Nach dem Update passen Buchungen und Kategorien nicht zusammen (\(violations.count) Zeilen).")
        }
    }
}
