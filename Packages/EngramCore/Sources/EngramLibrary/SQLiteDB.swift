import Foundation
import SQLite3

/// Anki 모음(SQLite)을 읽고 쓰는 데만 쓰는 작은 SQLite 감싸개
final class SQLiteDB {
    enum Value: Equatable {
        case int(Int64)
        case real(Double)
        case text(String)
        case blob(Data)
        case null

        var int: Int64? {
            switch self {
            case .int(let v): return v
            case .real(let v): return Int64(v)
            case .text(let s): return Int64(s)
            default: return nil
            }
        }

        var text: String? {
            switch self {
            case .text(let s): return s
            case .int(let v): return String(v)
            case .real(let v): return String(v)
            case .blob(let d): return String(data: d, encoding: .utf8)
            case .null: return nil
            }
        }
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { "SQLite: \(message)" }
    }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String, readOnly: Bool) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "열 수 없음"
            sqlite3_close(db)
            db = nil
            throw Failure(message: message)
        }
    }

    deinit { sqlite3_close(db) }

    private var lastError: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "?" }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure(message: lastError) }
    }

    /// 행마다 열 이름 → 값
    func query(_ sql: String, _ args: [Value] = []) throws -> [[String: Value]] {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        var rows: [[String: Value]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw Failure(message: lastError) }
            var row: [String: Value] = [:]
            for i in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, i))
                row[name] = column(stmt, i)
            }
            rows.append(row)
        }
        return rows
    }

    func run(_ sql: String, _ args: [Value]) throws {
        let stmt = try prepare(sql, args)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure(message: lastError) }
    }

    func tableNames() throws -> Set<String> {
        Set(try query("SELECT name FROM sqlite_master WHERE type='table'").compactMap { $0["name"]?.text })
    }

    private func prepare(_ sql: String, _ args: [Value]) throws -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure(message: lastError) }
        for (i, value) in args.enumerated() {
            let at = Int32(i + 1)
            switch value {
            case .int(let v): sqlite3_bind_int64(stmt, at, v)
            case .real(let v): sqlite3_bind_double(stmt, at, v)
            case .text(let s): sqlite3_bind_text(stmt, at, s, -1, Self.transient)
            case .blob(let d):
                _ = d.withUnsafeBytes { sqlite3_bind_blob(stmt, at, $0.baseAddress, Int32(d.count), Self.transient) }
            case .null: sqlite3_bind_null(stmt, at)
            }
        }
        return stmt
    }

    private func column(_ stmt: OpaquePointer?, _ i: Int32) -> Value {
        switch sqlite3_column_type(stmt, i) {
        case SQLITE_INTEGER: return .int(sqlite3_column_int64(stmt, i))
        case SQLITE_FLOAT: return .real(sqlite3_column_double(stmt, i))
        case SQLITE_TEXT: return .text(String(cString: sqlite3_column_text(stmt, i)))
        case SQLITE_BLOB:
            let n = Int(sqlite3_column_bytes(stmt, i))
            guard n > 0, let p = sqlite3_column_blob(stmt, i) else { return .blob(Data()) }
            return .blob(Data(bytes: p, count: n))
        default: return .null
        }
    }
}
