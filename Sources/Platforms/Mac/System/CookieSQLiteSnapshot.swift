#if os(macOS)
import Foundation
import SQLite3

enum CookieSQLiteSnapshot {
    static func hostCondition(column: String, domains: [String]) -> String {
        domains.map { "\(column) LIKE '%.\($0)' OR \(column) = '\($0)'" }.joined(separator: " OR ")
    }


    static func nameList(_ names: [String]) -> String {
        names.map { "'\($0)'" }.joined(separator: ", ")
    }

    static func probe(dbURL: URL, sql: String) -> Int64? {
        try? withCopy(at: dbURL) { db in
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return sqlite3_column_int64(stmt, 0)
        }
    }

    static func withCopy<T>(at dbURL: URL, query: (OpaquePointer) -> T?) throws -> T? {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("ippm-cookies-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let copiedDB = tempDir.appendingPathComponent("cookies.db")
        try fm.copyItem(at: dbURL, to: copiedDB)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: dbURL.path + suffix)
            if fm.fileExists(atPath: sidecar.path) {
                try? fm.copyItem(at: sidecar, to: URL(fileURLWithPath: copiedDB.path + suffix))
            }
        }

        var db: OpaquePointer?
        let rc = sqlite3_open_v2(copiedDB.path, &db, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        return query(db)
    }
}
#endif
