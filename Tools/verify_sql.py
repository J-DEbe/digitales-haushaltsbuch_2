#!/usr/bin/env python3
"""Prüft das SQL der Swift-Quellen gegen echtes SQLite (ohne Swift, ohne Abhängigkeiten).

  python3 Tools/verify_sql.py

1. Zieht die Migrationen aus Sources/HBStore/Migrations.swift und wendet sie Schritt für Schritt an
   (wie der Swift-Migrator: Transaktion pro Schritt, Fremdschlüssel kurz aus).
2. Prüft, dass jedes SQL-Statement der Repositories zum Schema passt.
3. Prüft die Schutzregeln der Datenbank mit „bösen“ Schreibzugriffen.
"""
import re, sqlite3, sys, tempfile, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
STORE = ROOT / "Sources" / "HBStore"

def migrations():
    text = (STORE / "Migrations.swift").read_text()
    found = dict(re.findall(r'static let (v\d+) = """\n(.*?)"""', text, re.S))
    return {int(k[1:]): v for k, v in found.items()}

def statements(script):
    buf = ""
    for line in script.splitlines(keepends=True):
        buf += line
        if sqlite3.complete_statement(buf):
            if buf.strip():
                yield buf
            buf = ""
    if buf.strip():
        raise SystemExit("Unvollständiges Statement:\n" + buf)

def apply(conn, version, sql):
    conn.execute("PRAGMA foreign_keys = OFF")
    conn.execute("BEGIN")
    try:
        for stmt in statements(sql):
            conn.execute(stmt)
        conn.execute("INSERT INTO schema_migrations(version, applied_at) VALUES(?, datetime('now'))", (version,))
        conn.execute("COMMIT")
    except Exception:
        conn.execute("ROLLBACK")
        raise
    finally:
        conn.execute("PRAGMA foreign_keys = ON")

def open_db(path=":memory:"):
    conn = sqlite3.connect(path, isolation_level=None)
    conn.execute("CREATE TABLE IF NOT EXISTS schema_migrations(version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)")
    return conn

def migrate(conn, only=None):
    done = {r[0] for r in conn.execute("SELECT version FROM schema_migrations")}
    for v, sql in sorted(migrations().items()):
        if v not in done and (only is None or v in only):
            apply(conn, v, sql)
    bad = conn.execute("PRAGMA foreign_key_check").fetchall()
    assert not bad, bad

failures = []
def check(label, ok):
    print(("  ok    " if ok else "  FAIL  ") + label)
    if not ok:
        failures.append(label)

def rejected(conn, sql, args=()):
    try:
        conn.execute(sql, args)
        conn.execute("ROLLBACK") if conn.in_transaction else None
        return False
    except sqlite3.Error:
        return True

# ---------------------------------------------------------------- 1. frische Datenbank
print("Frische Datenbank")
conn = open_db()
migrate(conn)
check("alle Migrationen angewendet", [r[0] for r in conn.execute("SELECT version FROM schema_migrations ORDER BY 1")] == sorted(migrations()))
check("neue Datenbank startet leer (keine Standardkategorien/Regeln)",
      conn.execute("SELECT COUNT(*) FROM categories").fetchone()[0] == 0
      and conn.execute("SELECT COUNT(*) FROM category_rules").fetchone()[0] == 0)
migrate(conn)
check("erneutes Migrieren ändert nichts", conn.execute("SELECT COUNT(*) FROM categories").fetchone()[0] == 0)

# ---------------------------------------------------------------- 2. Schutzregeln (Fremdschlüssel-Pragma AUS = wie ein fremdes Tool)
print("Schutzregeln (foreign_keys = OFF, wie ein fremdes Programm)")
conn.execute("PRAGMA foreign_keys = OFF")
conn.execute("INSERT INTO categories(name) VALUES('Gehalt'), ('Lebensmittel')")
inc = conn.execute("SELECT id FROM categories WHERE name='Gehalt'").fetchone()[0]
exp = conn.execute("SELECT id FROM categories WHERE name='Lebensmittel'").fetchone()[0]
INS = "INSERT INTO transactions(date,amount_cents,type,category_id,created_at,updated_at) VALUES(?,?,?,?,'x','x')"
check("gültige Buchung wird angenommen", not rejected(conn, INS, ("2026-12-11", 500, "expense", exp)))
check("Betrag 0 abgelehnt", rejected(conn, INS, ("2026-12-11", 0, "expense", exp)))
check("negativer Betrag abgelehnt", rejected(conn, INS, ("2026-12-11", -5, "expense", exp)))
check("Datum 'gestern' abgelehnt", rejected(conn, INS, ("gestern", 5, "expense", exp)))
check("Datum 30.02. abgelehnt", rejected(conn, INS, ("2026-02-30", 5, "expense", exp)))
check("Monat 13 abgelehnt", rejected(conn, INS, ("2026-13-01", 5, "expense", exp)))
check("Ausgabe auf Kategorie mit Einnahmen erlaubt (Art gehört zur Buchung)", not rejected(conn, INS, ("2026-12-11", 5, "expense", inc)))
check("nicht existierende Kategorie abgelehnt", rejected(conn, INS, ("2026-12-11", 5, "expense", 99999)))
check("unbekannte Art abgelehnt", rejected(conn, INS, ("2026-12-11", 5, "transfer", exp)))
check("Kategorie mit Buchungen nicht löschbar", rejected(conn, "DELETE FROM categories WHERE id=?", (exp,)))
check("Buchungsart ist änderbar (Art gehört zur Buchung, nicht zur Kategorie)",
      not rejected(conn, "UPDATE transactions SET type='income' WHERE amount_cents=500"))
conn.execute("UPDATE transactions SET type='expense' WHERE amount_cents=500")
conn.execute("INSERT INTO budgets VALUES(?,?,?,?)", (exp, 2026, 1, 1000))
check("Budget Monat 13 abgelehnt", rejected(conn, "INSERT INTO budgets VALUES(?,?,?,?)", (exp, 2026, 13, 1)))
check("negatives Budget abgelehnt", rejected(conn, "INSERT INTO budgets VALUES(?,?,?,?)", (exp, 2026, 2, -1)))
check("Kategorie mit Budget nicht löschbar", rejected(conn, "DELETE FROM categories WHERE id=?", (exp,)))
conn.execute("PRAGMA foreign_keys = ON")

# ---------------------------------------------------------------- 2b. Löschen einer Kategorie: Schutz, Umhängen von Buchungen und Budgets
print("Kategorie löschen: Schutz und Umhängen auf eine Zielkategorie")
dele = open_db()
migrate(dele)
dele.execute("INSERT INTO categories(name) VALUES('Ausgaben'), ('Haustier'), ('Freizeit'), ('Einnahmen')")
cat = {name: dele.execute("SELECT id FROM categories WHERE name = ?", (name,)).fetchone()[0]
       for name in ("Ausgaben", "Haustier", "Freizeit", "Einnahmen")}
dele.execute(INS, ("2026-12-11", 500, "expense", cat["Ausgaben"]))
dele.execute("INSERT INTO category_rules(keyword, category_id) VALUES('test', ?)", (cat["Freizeit"],))
dele.execute("INSERT INTO budgets VALUES(?,?,?,?)", (cat["Ausgaben"], 2026, 3, 10_000))
dele.execute("INSERT INTO budgets VALUES(?,?,?,?)", (cat["Haustier"], 2026, 3, 5_000))
dele.execute("INSERT INTO budgets VALUES(?,?,?,?)", (cat["Haustier"], 2026, 5, 100))

check("ungenutzte Kategorie ist löschbar", not rejected(dele, "DELETE FROM categories WHERE id=?", (cat["Freizeit"],)))
check("Stichwort-Regeln verschwinden mit der Kategorie (CASCADE)",
      dele.execute("SELECT COUNT(*) FROM category_rules WHERE category_id=?", (cat["Freizeit"],)).fetchone()[0] == 0)
try:
    dele.execute("DELETE FROM categories WHERE id=?", (cat["Ausgaben"],))
    check("verwendete Kategorie wird mit klarer Meldung abgelehnt", False)
except sqlite3.Error as e:
    check("verwendete Kategorie wird mit klarer Meldung abgelehnt", "Kategorie wird noch verwendet" in str(e))

REASSIGN = "UPDATE transactions SET category_id = ?, updated_at = 'x' WHERE category_id = ?"
check("Umhängen auf beliebige Kategorie erlaubt (kein Art-Filter mehr)",
      not rejected(dele, REASSIGN, (cat["Einnahmen"], cat["Ausgaben"])))
dele.execute(REASSIGN, (cat["Ausgaben"], cat["Einnahmen"]))   # zurück, damit die Prüfung unten Ausgaben noch belegt
# Budget-Umhängen wie im Repository: gleiche Monate addieren, dann Quelle leeren.
check("Budgets werden auf die Zielkategorie addiert", not rejected(dele, """
    INSERT INTO budgets(category_id, year, month, amount_cents)
    SELECT ?, year, month, amount_cents FROM budgets WHERE category_id = ?
    ON CONFLICT(category_id, year, month)
    DO UPDATE SET amount_cents = amount_cents + excluded.amount_cents""", (cat["Haustier"], cat["Ausgaben"])))
dele.execute("DELETE FROM budgets WHERE category_id = ?", (cat["Ausgaben"],))
check("gleicher Monat addiert (März: 5.000 + 10.000)",
      dele.execute("SELECT amount_cents FROM budgets WHERE category_id=? AND month=3", (cat["Haustier"],)).fetchone()[0] == 15_000)
check("Monat ohne Gegenstück bleibt (Mai)",
      dele.execute("SELECT amount_cents FROM budgets WHERE category_id=? AND month=5", (cat["Haustier"],)).fetchone()[0] == 100)
check("Quelle hat keine Budgets mehr",
      dele.execute("SELECT COUNT(*) FROM budgets WHERE category_id=?", (cat["Ausgaben"],)).fetchone()[0] == 0)
check("Buchungen hängen nach dem Umhängen an der Zielkategorie",
      not rejected(dele, REASSIGN, (cat["Haustier"], cat["Ausgaben"]))
      and dele.execute("SELECT COUNT(*) FROM transactions WHERE category_id=?", (cat["Haustier"],)).fetchone()[0] == 1)
check("nach dem Umhängen ist die Quelle löschbar", not rejected(dele, "DELETE FROM categories WHERE id=?", (cat["Ausgaben"],)))

# ---------------------------------------------------------------- 2c. Von vorn beginnen: alles löschen
print("Von vorn beginnen: vollständiges Löschen inklusive Einstellungen")
wipe = open_db()
migrate(wipe)
wipe.execute("INSERT INTO categories(name) VALUES('Ausgaben'), ('Gehalt')")
ausgaben = wipe.execute("SELECT id FROM categories WHERE name='Ausgaben'").fetchone()[0]
wipe.execute(INS, ("2026-12-11", 500, "expense", ausgaben))
wipe.execute("INSERT INTO category_rules(keyword, category_id) VALUES('test', ?)", (ausgaben,))
wipe.execute("INSERT INTO budgets VALUES(?,?,?,?)", (ausgaben, 2026, 3, 10_000))
wipe.execute("UPDATE settings SET value='USD' WHERE key='currency'")
# Reihenfolge wie in DatabaseManager.resetEverything: Kinder zuerst (Fremdschlüssel RESTRICT).
for stmt in ["DELETE FROM budgets",
             "DELETE FROM transactions",
             "DELETE FROM categories",          # Stichwort-Regeln verschwinden per CASCADE
             "DELETE FROM settings",
             "INSERT INTO settings(key, value) VALUES('currency', 'EUR'), ('fiscal_year_start_month', '1')"]:
    wipe.execute(stmt)
check("alle Datentabellen sind leer", all(
    wipe.execute("SELECT COUNT(*) FROM " + t).fetchone()[0] == 0
    for t in ("categories", "transactions", "category_rules", "budgets")))
check("Einstellungen zurück auf die Startwerte",
      dict(wipe.execute("SELECT key, value FROM settings")) == {"currency": "EUR", "fiscal_year_start_month": "1"})
wipe.execute("INSERT INTO categories(name) VALUES('Neu')")
neu = wipe.execute("SELECT id FROM categories WHERE name='Neu'").fetchone()[0]
check("nach dem Löschen ist die Datenbank wieder voll benutzbar",
      not rejected(wipe, INS, ("2026-12-12", 700, "expense", neu)))

# ---------------------------------------------------------------- 3. Papierkorb & View
print("Papierkorb und v_effective")
conn.execute("UPDATE transactions SET deleted_at='2026-12-11T10:00:00Z' WHERE amount_cents=500")
check("gelöschte Buchung fehlt in v_effective", conn.execute("SELECT COUNT(*) FROM v_effective").fetchone()[0] == 1)  # nur die 5-Cent-Buchung bleibt
conn.execute("UPDATE transactions SET deleted_at=NULL")
check("wiederhergestellte Buchung ist wieder da", conn.execute("SELECT COUNT(*) FROM v_effective").fetchone()[0] == 2)

# ---------------------------------------------------------------- 3b. Fremdwährungen (Migration 6)
print("Fremdwährungen: Kurs-Schnappschuss und Umrechnung in v_effective")
cur = open_db()
migrate(cur)
cur.execute("INSERT INTO categories(name) VALUES('Ausgaben')")
exp_id = cur.execute("SELECT id FROM categories WHERE name='Ausgaben'").fetchone()[0]
CUR_INS = "INSERT INTO transactions(date,amount_cents,type,category_id,currency,rate_ppm,created_at,updated_at) VALUES(?,?,?,?,?,?, 'x','x')"
check("gültige USD-Buchung wird angenommen", not rejected(cur, CUR_INS, ("2026-12-11", 8500, "expense", exp_id, "USD", 923456)))
check("INSERT ohne die neuen Spalten funktioniert weiter (Standard EUR)", not rejected(cur, INS, ("2026-12-12", 500, "expense", exp_id)))
check("Kleinschreibung 'usd' abgelehnt", rejected(cur, CUR_INS, ("2026-12-11", 5, "expense", exp_id, "usd", 923456)))
check("Zwei-Buchstaben-Code abgelehnt", rejected(cur, CUR_INS, ("2026-12-11", 5, "expense", exp_id, "EU", 923456)))
check("Kurs 0 abgelehnt", rejected(cur, CUR_INS, ("2026-12-11", 5, "expense", exp_id, "USD", 0)))
check("Kurs über 100 € je Einheit abgelehnt", rejected(cur, CUR_INS, ("2026-12-11", 5, "expense", exp_id, "USD", 100000001)))
check("USD wird in Euro umgerechnet (85,00 $ × 0,923456 → 78,49 €)",
      cur.execute("SELECT v.effective_cents FROM v_effective v JOIN transactions t ON t.id = v.id WHERE t.currency='USD'").fetchone()[0] == 7849)
check("EUR bleibt unverändert",
      cur.execute("SELECT v.effective_cents FROM v_effective v JOIN transactions t ON t.id = v.id WHERE t.currency='EUR'").fetchone()[0] == 500)

# ---------------------------------------------------------------- 4. Update einer Datenbank einer früheren App-Version
print("Update einer Altdatenbank (Schema 1/2) ohne Datenverlust")
old = open_db()
for v in (1, 2):
    apply(old, v, migrations()[v])   # Schema 1/2, wie es eine frühere App-Version angelegt hat
# Alte Datenbanken bringen eigene Kategorien und Regeln mit (die alten Standarddaten aus v1/v2
# wurden entfernt); für den Test werden zwei Kategorien explizit angelegt.
old.execute("INSERT INTO categories(name, type) VALUES('Lebensmittel', 'expense'), ('Gehalt', 'income')")
food_id = old.execute("SELECT id FROM categories WHERE type='expense' LIMIT 1").fetchone()[0]
income_id = old.execute("SELECT id FROM categories WHERE type='income' LIMIT 1").fetchone()[0]
old.execute("INSERT INTO transactions(date,amount_cents,type,category_id,description,created_at,updated_at) "
            "VALUES('2026-11-03',4250,'expense',?,'REWE','x','x'),('2026-11-01',300000,'income',?,'Lohn','x','x')",
            (food_id, income_id))
before = old.execute("SELECT id,date,amount_cents,type,category_id,description FROM transactions ORDER BY id").fetchall()
migrate(old)
after = old.execute("SELECT id,date,amount_cents,type,category_id,description FROM transactions ORDER BY id").fetchall()
check("Buchungen unverändert (IDs, Beträge, Texte)", before == after)
check("Altdaten sind EUR mit Einheitskurs", old.execute(
    "SELECT COUNT(*) FROM transactions WHERE currency <> 'EUR' OR rate_ppm <> 1000000").fetchone()[0] == 0)

print("Update scheitert sauber bei kaputten Altdaten")
bad = open_db()
for v in (1, 2):
    apply(bad, v, migrations()[v])
bad.execute("INSERT INTO categories(name, type) VALUES('Ausgaben', 'expense')")
bad_cat = bad.execute("SELECT id FROM categories LIMIT 1").fetchone()[0]
bad.execute("INSERT INTO transactions(date,amount_cents,type,category_id,description,created_at,updated_at) "
            "VALUES('gestern',100,'expense',?,'x','x','x')", (bad_cat,))
try:
    migrate(bad)
    check("kaputtes Datum stoppt das Update", False)
except sqlite3.Error:
    check("kaputtes Datum stoppt das Update", True)
    check("…und die alte Tabelle ist unverändert (Rollback)",
          bad.execute("SELECT COUNT(*) FROM transactions").fetchone()[0] == 1
          and [r[0] for r in bad.execute("SELECT version FROM schema_migrations ORDER BY 1")] == [1, 2])

# ---------------------------------------------------------------- 5. Repository-SQL gegen das Schema prüfen
print("Repository-SQL passt zum Schema")
count = expected = 0
for path in sorted(STORE.glob("SQLite*Repository.swift")):
    src = path.read_text()
    expected += len(re.findall(r"\bdb\.(?:run|query)\(", src))
    sqls = re.findall(r'"""\n(\s*(?:SELECT|INSERT|UPDATE|DELETE)\b.*?)"""', src, re.S)
    sqls += re.findall(r'"((?:SELECT|INSERT|UPDATE|DELETE)\b[^"\n]*)"', src)
    for sql in sqls:
        n = sql.count("?")
        try:
            conn.execute("EXPLAIN " + sql, [None] * n)
            count += 1
        except sqlite3.Error as e:
            check(f"{path.name}: {' '.join(sql.split())[:60]}… -> {e}", False)
check(f"alle {expected} Statements der Repositories vorbereitet (gefunden: {count})", count == expected)

# ---------------------------------------------------------------- 6. Index wird für Berichte genutzt
print("Abfragepläne")
plan = " ".join(r[3] for r in conn.execute(
    "EXPLAIN QUERY PLAN SELECT category_id, type, CAST(substr(date,6,2) AS INTEGER) AS m, SUM(effective_cents) "
    "FROM v_effective WHERE date >= '2026-01-01' AND date < '2027-01-01' GROUP BY category_id, type, m"))
check("Jahresbericht nutzt den Berichts-Index", "idx_transactions_report" in plan)

print()
if failures:
    print(f"{len(failures)} Prüfung(en) fehlgeschlagen")
    sys.exit(1)
print("Alle Prüfungen bestanden")
