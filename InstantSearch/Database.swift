//
//  Database.swift
//  InstantSearch
//

import Foundation
import SQLite3

enum DatabaseError: LocalizedError {
    case failedToCreateAppSupportDirectory(URL)
    case failedToOpenDatabase(path: String, message: String)
    case failedToPrepareStatement(message: String)
    case sqliteError(message: String)

    var errorDescription: String? {
        switch self {
        case .failedToCreateAppSupportDirectory(let url):
            return "Could not create Application Support directory at \(url.path)."
        case .failedToOpenDatabase(let path, let message):
            return "Could not open SQLite database at \(path): \(message)"
        case .failedToPrepareStatement(let message):
            return "Could not prepare SQLite statement: \(message)"
        case .sqliteError(let message):
            return "SQLite error: \(message)"
        }
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private struct PathQueryRequest {
    let normalizedPath: String
    let isDirectoryListing: Bool
}

/// Thin sqlite3 wrapper with prepared statements for fast repeated queries.
final class Database {
    private var connection: OpaquePointer?
    private var upsertStatement: OpaquePointer?
    private var deleteStatement: OpaquePointer?
    private var deleteByPrefixStatement: OpaquePointer?
    private var searchByNamePrefixStatement: OpaquePointer?
    private var searchByNameContainsStatement: OpaquePointer?
    private var searchByPathPrefixStatement: OpaquePointer?
    private var listDirectoryChildrenStatement: OpaquePointer?
    private var rowCountStatement: OpaquePointer?
    let dbPath: String

    init(dbPath: String) throws {
        self.dbPath = dbPath
        try Self.ensureParentDirectoryExists(for: dbPath)
        try open()
        try migrate()
        try prepareStatements()
    }

    deinit {
        sqlite3_finalize(upsertStatement)
        sqlite3_finalize(deleteStatement)
        sqlite3_finalize(deleteByPrefixStatement)
        sqlite3_finalize(searchByNamePrefixStatement)
        sqlite3_finalize(searchByNameContainsStatement)
        sqlite3_finalize(searchByPathPrefixStatement)
        sqlite3_finalize(listDirectoryChildrenStatement)
        sqlite3_finalize(rowCountStatement)
        sqlite3_close(connection)
    }

    static func makeDefault() throws -> Database {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = appSupport.appendingPathComponent("InstantSearch", isDirectory: true)
        let dbURL = folder.appendingPathComponent("index.sqlite", isDirectory: false)
        return try Database(dbPath: dbURL.path)
    }

    func migrate() throws {
        try execute(sql: "PRAGMA journal_mode = WAL;")
        try execute(sql: "PRAGMA synchronous = NORMAL;")

        try execute(sql: """
            CREATE TABLE IF NOT EXISTS files (
                path TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                lower_name TEXT NOT NULL,
                lower_path TEXT NOT NULL DEFAULT '',
                is_directory INTEGER NOT NULL,
                size INTEGER NOT NULL,
                modified_at REAL NOT NULL
            );
            """)

        if try !hasColumn(named: "lower_path", table: "files") {
            try execute(sql: "ALTER TABLE files ADD COLUMN lower_path TEXT NOT NULL DEFAULT '';")
        }

        try execute(sql: "UPDATE files SET lower_path = lower(path) WHERE lower_path = '' OR lower_path IS NULL;")

        try execute(sql: "CREATE INDEX IF NOT EXISTS idx_files_lower_name ON files(lower_name);")
        try execute(sql: "CREATE INDEX IF NOT EXISTS idx_files_lower_path ON files(lower_path);")
        try execute(sql: "CREATE INDEX IF NOT EXISTS idx_files_modified_at ON files(modified_at);")
    }

    func beginTransaction() throws {
        try execute(sql: "BEGIN TRANSACTION;")
    }

    func commit() throws {
        try execute(sql: "COMMIT;")
    }

    func rollback() throws {
        try execute(sql: "ROLLBACK;")
    }

    func clearAll() throws {
        try execute(sql: "DELETE FROM files;")
    }

    func upsert(_ item: IndexedFile) throws {
        guard let statement = upsertStatement else {
            throw DatabaseError.sqliteError(message: "Upsert statement is not prepared.")
        }

        try bindText(item.fullPath, to: statement, at: 1)
        try bindText(item.name, to: statement, at: 2)
        try bindText(item.lowerName, to: statement, at: 3)
        try bindText(item.fullPath.lowercased(), to: statement, at: 4)
        try bindInt(item.isDirectory ? 1 : 0, to: statement, at: 5)
        try bindInt64(item.size, to: statement, at: 6)
        try bindDouble(item.modifiedAt.timeIntervalSince1970, to: statement, at: 7)

        let rc = sqlite3_step(statement)
        defer { reset(statement) }

        guard rc == SQLITE_DONE else {
            throw lastSQLiteError()
        }
    }

    func delete(path: String) throws {
        guard let statement = deleteStatement else {
            throw DatabaseError.sqliteError(message: "Delete statement is not prepared.")
        }

        try bindText(path, to: statement, at: 1)
        let rc = sqlite3_step(statement)
        defer { reset(statement) }

        guard rc == SQLITE_DONE else {
            throw lastSQLiteError()
        }
    }

    func deleteByPrefix(_ pathPrefix: String) throws {
        guard let statement = deleteByPrefixStatement else {
            throw DatabaseError.sqliteError(message: "Delete-by-prefix statement is not prepared.")
        }

        let escapedPrefix = escapeForLike(pathPrefix.lowercased())
        let pattern = "\(escapedPrefix)/%"

        try bindText(pattern, to: statement, at: 1)
        let rc = sqlite3_step(statement)
        defer { reset(statement) }

        guard rc == SQLITE_DONE else {
            throw lastSQLiteError()
        }
    }

    func search(query: String, limit: Int) throws -> [SearchResult] {
        let safeLimit = max(1, min(limit, 500))

        if let pathQuery = normalizedPathQuery(from: query) {
            if pathQuery.isDirectoryListing {
                return try searchDirectChildren(inDirectoryPath: pathQuery.normalizedPath, limit: safeLimit)
            }
            return try searchByPathPrefix(pathQuery.normalizedPath, limit: safeLimit)
        }

        return try searchByName(query: query, limit: safeLimit)
    }

    func rowCount() throws -> Int {
        guard let statement = rowCountStatement else {
            throw DatabaseError.sqliteError(message: "Row count statement is not prepared.")
        }

        let rc = sqlite3_step(statement)
        defer { reset(statement) }

        if rc == SQLITE_ROW {
            return Int(sqlite3_column_int64(statement, 0))
        }
        throw lastSQLiteError()
    }

    private func searchByName(query: String, limit: Int) throws -> [SearchResult] {
        let normalizedQuery = query.lowercased()

        let prefixResults = try runNameSearch(
            statement: searchByNamePrefixStatement,
            pattern: "\(escapeForLike(normalizedQuery))%",
            limit: limit
        )

        // For very short queries, avoid expensive contains scans.
        if normalizedQuery.count < 3 {
            return prefixResults
        }

        // Prefix results feel instant and use index-friendly LIKE.
        if prefixResults.count >= limit || prefixResults.count >= min(24, limit) {
            return prefixResults
        }

        let containsResults = try runNameSearch(
            statement: searchByNameContainsStatement,
            pattern: "%\(escapeForLike(normalizedQuery))%",
            limit: limit
        )

        var merged = prefixResults
        var seen = Set(prefixResults.map(\.id))

        for result in containsResults where !seen.contains(result.id) {
            merged.append(result)
            seen.insert(result.id)
            if merged.count >= limit {
                break
            }
        }
        return merged
    }

    private func searchByPathPrefix(_ pathPrefix: String, limit: Int) throws -> [SearchResult] {
        guard let statement = searchByPathPrefixStatement else {
            throw DatabaseError.sqliteError(message: "Path search statement is not prepared.")
        }

        let pattern = "\(escapeForLike(pathPrefix))%"
        try bindText(pattern, to: statement, at: 1)
        try bindInt(limit, to: statement, at: 2)

        return try collectResults(from: statement)
    }

    private func searchDirectChildren(inDirectoryPath directoryPath: String, limit: Int) throws -> [SearchResult] {
        guard let statement = listDirectoryChildrenStatement else {
            throw DatabaseError.sqliteError(message: "Directory listing statement is not prepared.")
        }

        let normalizedDirectory = directoryPath.hasSuffix("/") ? String(directoryPath.dropLast()) : directoryPath
        let directoryPrefix = "\(normalizedDirectory)/"
        let pattern = "\(escapeForLike(directoryPrefix))%"
        let startIndex = directoryPrefix.count + 1 // SQLite substr uses 1-based indexes.

        try bindText(pattern, to: statement, at: 1)
        try bindInt(startIndex, to: statement, at: 2)
        try bindInt(limit, to: statement, at: 3)

        return try collectResults(from: statement)
    }

    private func collectResults(from statement: OpaquePointer) throws -> [SearchResult] {
        var results: [SearchResult] = []

        while true {
            let rc = sqlite3_step(statement)
            if rc == SQLITE_ROW {
                let name = readText(column: 0, from: statement)
                let fullPath = readText(column: 1, from: statement)
                let isDirectory = sqlite3_column_int(statement, 2) != 0
                let size = sqlite3_column_int64(statement, 3)
                let modifiedAt = Date(timeIntervalSince1970: sqlite3_column_double(statement, 4))

                results.append(
                    SearchResult(
                        name: name,
                        fullPath: fullPath,
                        isDirectory: isDirectory,
                        size: size,
                        modifiedAt: modifiedAt
                    )
                )
                continue
            }

            if rc == SQLITE_DONE {
                break
            }

            defer { reset(statement) }
            throw lastSQLiteError()
        }

        reset(statement)
        return results
    }

    private func normalizedPathQuery(from query: String) -> PathQueryRequest? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/") else { return nil }

        let isDirectoryListing = trimmed.hasSuffix("/")
        var inputPath = trimmed

        if inputPath.hasPrefix("~/") {
            inputPath = NSHomeDirectory() + "/" + inputPath.dropFirst(2)
        } else if inputPath.hasPrefix("/") {
            // absolute path as-is
        } else if inputPath.hasPrefix("./") {
            inputPath = NSHomeDirectory() + "/" + inputPath.dropFirst(2)
        } else {
            inputPath = NSHomeDirectory() + "/" + inputPath
        }

        if isDirectoryListing {
            while inputPath.count > 1 && inputPath.hasSuffix("/") {
                inputPath.removeLast()
            }
        }

        let normalized = URL(fileURLWithPath: inputPath).standardizedFileURL.path.lowercased()
        return PathQueryRequest(normalizedPath: normalized, isDirectoryListing: isDirectoryListing)
    }

    private func escapeForLike(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    private func open() throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(dbPath, &db, flags, nil) != SQLITE_OK {
            let message = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            throw DatabaseError.failedToOpenDatabase(path: dbPath, message: message)
        }
        connection = db
        sqlite3_busy_timeout(db, 5_000)
    }

    private func execute(sql: String) throws {
        guard let connection else {
            throw DatabaseError.sqliteError(message: "Database connection is nil.")
        }

        var errorPointer: UnsafeMutablePointer<Int8>?
        if sqlite3_exec(connection, sql, nil, nil, &errorPointer) != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? "Unknown sqlite3_exec error"
            sqlite3_free(errorPointer)
            throw DatabaseError.sqliteError(message: message)
        }
    }

    private func hasColumn(named columnName: String, table: String) throws -> Bool {
        guard let connection else {
            throw DatabaseError.sqliteError(message: "Database connection is nil.")
        }

        let sql = "PRAGMA table_info(\(table));"
        var statement: OpaquePointer?
        if sqlite3_prepare_v2(connection, sql, -1, &statement, nil) != SQLITE_OK {
            throw lastSQLiteError()
        }
        guard let statement else {
            throw DatabaseError.sqliteError(message: "PRAGMA table_info statement is nil.")
        }
        defer { sqlite3_finalize(statement) }

        while sqlite3_step(statement) == SQLITE_ROW {
            let column = readText(column: 1, from: statement)
            if column.caseInsensitiveCompare(columnName) == .orderedSame {
                return true
            }
        }

        return false
    }

    private func prepareStatements() throws {
        upsertStatement = try prepare(sql: """
            INSERT INTO files(path, name, lower_name, lower_path, is_directory, size, modified_at)
            VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
            ON CONFLICT(path) DO UPDATE SET
                name = excluded.name,
                lower_name = excluded.lower_name,
                lower_path = excluded.lower_path,
                is_directory = excluded.is_directory,
                size = excluded.size,
                modified_at = excluded.modified_at;
            """)

        deleteStatement = try prepare(sql: """
            DELETE FROM files
            WHERE path = ?1;
            """)

        deleteByPrefixStatement = try prepare(sql: """
            DELETE FROM files
            WHERE lower_path LIKE ?1 ESCAPE '\\';
            """)

        searchByNamePrefixStatement = try prepare(sql: """
            SELECT name, path, is_directory, size, modified_at
            FROM files
            WHERE lower_name LIKE ?1 ESCAPE '\\'
            ORDER BY is_directory DESC, modified_at DESC
            LIMIT ?2;
            """)

        searchByNameContainsStatement = try prepare(sql: """
            SELECT name, path, is_directory, size, modified_at
            FROM files
            WHERE lower_name LIKE ?1 ESCAPE '\\'
            ORDER BY is_directory DESC, modified_at DESC
            LIMIT ?2;
            """)

        searchByPathPrefixStatement = try prepare(sql: """
            SELECT name, path, is_directory, size, modified_at
            FROM files
            WHERE lower_path LIKE ?1 ESCAPE '\\'
            ORDER BY is_directory DESC, modified_at DESC
            LIMIT ?2;
            """)

        listDirectoryChildrenStatement = try prepare(sql: """
            SELECT name, path, is_directory, size, modified_at
            FROM files
            WHERE lower_path LIKE ?1 ESCAPE '\\'
              AND instr(substr(lower_path, ?2), '/') = 0
            ORDER BY is_directory DESC, name COLLATE NOCASE ASC
            LIMIT ?3;
            """)

        rowCountStatement = try prepare(sql: """
            SELECT COUNT(*) FROM files;
            """)
    }

    private func runNameSearch(statement: OpaquePointer?, pattern: String, limit: Int) throws -> [SearchResult] {
        guard let statement else {
            throw DatabaseError.sqliteError(message: "Name search statement is not prepared.")
        }

        try bindText(pattern, to: statement, at: 1)
        try bindInt(limit, to: statement, at: 2)

        return try collectResults(from: statement)
    }

    private func prepare(sql: String) throws -> OpaquePointer {
        guard let connection else {
            throw DatabaseError.sqliteError(message: "Database connection is nil.")
        }

        var statement: OpaquePointer?
        if sqlite3_prepare_v2(connection, sql, -1, &statement, nil) != SQLITE_OK {
            throw DatabaseError.failedToPrepareStatement(message: lastSQLiteErrorMessage())
        }

        guard let statement else {
            throw DatabaseError.failedToPrepareStatement(message: "sqlite3_prepare_v2 returned nil statement.")
        }
        return statement
    }

    private func bindText(_ value: String, to statement: OpaquePointer, at index: Int32) throws {
        if sqlite3_bind_text(statement, index, value, -1, sqliteTransient) != SQLITE_OK {
            throw lastSQLiteError()
        }
    }

    private func bindInt(_ value: Int, to statement: OpaquePointer, at index: Int32) throws {
        if sqlite3_bind_int(statement, index, Int32(value)) != SQLITE_OK {
            throw lastSQLiteError()
        }
    }

    private func bindInt64(_ value: Int64, to statement: OpaquePointer, at index: Int32) throws {
        if sqlite3_bind_int64(statement, index, sqlite3_int64(value)) != SQLITE_OK {
            throw lastSQLiteError()
        }
    }

    private func bindDouble(_ value: Double, to statement: OpaquePointer, at index: Int32) throws {
        if sqlite3_bind_double(statement, index, value) != SQLITE_OK {
            throw lastSQLiteError()
        }
    }

    private func readText(column: Int32, from statement: OpaquePointer) -> String {
        guard let value = sqlite3_column_text(statement, column) else {
            return ""
        }
        return String(cString: value)
    }

    private func reset(_ statement: OpaquePointer) {
        sqlite3_reset(statement)
        sqlite3_clear_bindings(statement)
    }

    private func lastSQLiteError() -> DatabaseError {
        DatabaseError.sqliteError(message: lastSQLiteErrorMessage())
    }

    private func lastSQLiteErrorMessage() -> String {
        guard let connection else {
            return "Unknown SQLite error (no connection)."
        }
        return String(cString: sqlite3_errmsg(connection))
    }

    private static func ensureParentDirectoryExists(for dbPath: String) throws {
        let dbURL = URL(fileURLWithPath: dbPath)
        let parent = dbURL.deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            throw DatabaseError.failedToCreateAppSupportDirectory(parent)
        }
    }
}
