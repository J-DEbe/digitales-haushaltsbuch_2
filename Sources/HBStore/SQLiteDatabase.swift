import Foundation
import SQLite3
import HBCore

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Eine Zeile eines Abfrageergebnisses. Spalten werden über ihren Index (0, 1, 2 …) gelesen.
struct Row {
    fileprivate let statement: OpaquePointer

    func int(_ column: Int) -> Int64 { sqlite3_column_int64(statement, Int32(column)) }

    func text(_ column: Int) -> String {
        guard let pointer = sqlite3_column_text(statement, Int32(column)) else { return "" }
        return String(cString: pointer)
    }
}

/// Dünner Wrapper um die SQLite-C-Schnittstelle des Systems (keine externe Bibliothek).
/// Nicht thread-sicher: Die App nutzt eine Verbindung auf dem Main-Thread.
///
/// Parameter werden als `[Any?]` übergeben: `Int`, `Int64`, `String` oder `nil`.
final class SQLiteDatabase {
    private var handle: OpaquePointer?
    private var inTransaction = false

    /// Öffnet (oder erzeugt) die Datei und schaltet die Schutzeinstellungen ein:
    /// Fremdschlüssel an, WAL-Modus (Absturzsicherheit, parallele Leser), volle Synchronisation.
    init(path: String) throws {
        var opened: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &opened, flags, nil) == SQLITE_OK, let connection = opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "Datei kann nicht geöffnet werden"
            if let opened { sqlite3_close(opened) }
            throw LedgerError.database(message)
        }
        handle = connection
        sqlite3_busy_timeout(connection, 5000)
        try exec("PRAGMA foreign_keys = ON; PRAGMA journal_mode = WAL; PRAGMA synchronous = FULL;")
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
    }

    var lastInsertRowID: Int64 { sqlite3_last_insert_rowid(handle) }

    /// Führt ein oder mehrere SQL-Statements ohne Parameter aus.
    func exec(_ sql: String) throws {
        var errorPointer: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &errorPointer) != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? "unbekannter Fehler"
            sqlite3_free(errorPointer)
            throw LedgerError.database(message)
        }
    }

    /// Führt ein Statement mit Parametern aus. Gibt die Zahl der geänderten Zeilen zurück.
    @discardableResult
    func run(_ sql: String, _ args: [Any?] = []) throws -> Int {
        let statement = try prepare(sql, args)
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else { throw lastError() }
        return Int(sqlite3_changes(handle))
    }

    /// Führt eine Abfrage aus und wandelt jede Zeile mit `map` um.
    func query<T>(_ sql: String, _ args: [Any?] = [], _ map: (Row) throws -> T) throws -> [T] {
        let statement = try prepare(sql, args)
        defer { sqlite3_finalize(statement) }
        var results: [T] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                results.append(try map(Row(statement: statement)))
            } else if code == SQLITE_DONE {
                break
            } else {
                throw lastError()
            }
        }
        return results
    }

    /// Alles oder nichts: Bei einem Fehler wird zurückgerollt. Verschachtelte Aufrufe laufen in der äußeren Transaktion.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        if inTransaction { return try body() }
        try exec("BEGIN IMMEDIATE")
        inTransaction = true
        do {
            let result = try body()
            try exec("COMMIT")
            inTransaction = false
            return result
        } catch {
            inTransaction = false
            _ = try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: intern

    private func lastError() -> LedgerError {
        LedgerError.database(String(cString: sqlite3_errmsg(handle)))
    }

    private func prepare(_ sql: String, _ args: [Any?]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let prepared = statement else {
            let error = lastError()
            sqlite3_finalize(statement)
            throw error
        }
        for (offset, argument) in args.enumerated() {
            let index = Int32(offset + 1)
            let code: Int32
            if let value = argument {
                switch value {
                case let v as Int64: code = sqlite3_bind_int64(prepared, index, v)
                case let v as Int: code = sqlite3_bind_int64(prepared, index, Int64(v))
                case let v as String: code = sqlite3_bind_text(prepared, index, v, -1, sqliteTransient)
                default:
                    sqlite3_finalize(prepared)
                    throw LedgerError.database("Nicht unterstützter Parametertyp")
                }
            } else {
                code = sqlite3_bind_null(prepared, index)
            }
            if code != SQLITE_OK {
                let error = lastError()
                sqlite3_finalize(prepared)
                throw error
            }
        }
        return prepared
    }
}
