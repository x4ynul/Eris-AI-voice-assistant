import Foundation
import SQLite3

/// One SQLite file. macOS brings SQLite along, so nothing is added to the app. Used on the main thread only.
final class Database {
    private var handle: OpaquePointer?

    init(_ file: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if !files.fileExists(atPath: file.path) { files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
        let result = sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE, nil)
        do {
            guard result == SQLITE_OK else { throw problem(result) }
            sqlite3_busy_timeout(handle, 2000)
            try run("pragma secure_delete = on") // what is forgotten is overwritten, not only left out
            try run("select count(*) from sqlite_master") // opening alone doesn't look at the file
        } catch {
            sqlite3_close_v2(handle)
            handle = nil
            throw error
        }
    }
    deinit { sqlite3_close_v2(handle) }

    /// `values` replace the question marks: text, numbers or nil. Returns the rows, if there are any.
    @discardableResult func run(_ sql: String, _ values: Any?...) throws -> [[Any?]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        var result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK else { throw problem(result) }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case let text as String: // with its length, because a text may hold a zero
                let bytes = Array(text.utf8)
                result = sqlite3_bind_text(statement, place, bytes.map(CChar.init(bitPattern:)), Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let number as Double: result = sqlite3_bind_double(statement, place, number)
            case nil: result = sqlite3_bind_null(statement, place)
            default: preconditionFailure("The database takes only text and numbers")
            }
            guard result == SQLITE_OK else { throw problem(result) }
        }
        var rows: [[Any?]] = []
        while true {
            result = sqlite3_step(statement)
            if result == SQLITE_DONE { return rows }
            guard result == SQLITE_ROW else { throw problem(result) }
            rows.append((0..<sqlite3_column_count(statement)).map { column in
                switch sqlite3_column_type(statement, column) {
                case SQLITE_NULL: nil
                case SQLITE_INTEGER, SQLITE_FLOAT: sqlite3_column_double(statement, column)
                default: String(decoding: UnsafeRawBufferPointer(start: sqlite3_column_text(statement, column), count: Int(sqlite3_column_bytes(statement, column))), as: UTF8.self)
                }
            })
        }
    }

    /// All of it, or nothing.
    func together(isReading: Bool = false, _ work: () throws -> Void) throws {
        try run(isReading ? "begin" : "begin immediate")
        do {
            try work()
            try run("commit")
        } catch {
            _ = try? run("rollback")
            throw error
        }
    }

    /// In the words that macOS uses for files, so that the user hears the same reasons.
    private func problem(_ code: Int32) -> Error {
        switch code & 0xFF {
        case SQLITE_FULL: CocoaError(.fileWriteOutOfSpace)
        case SQLITE_READONLY, SQLITE_PERM, SQLITE_CANTOPEN: CocoaError(.fileWriteNoPermission)
        case SQLITE_CORRUPT, SQLITE_NOTADB: CocoaError(.fileReadCorruptFile)
        default: NSError(domain: "SQLite", code: Int(code))
        }
    }
}
