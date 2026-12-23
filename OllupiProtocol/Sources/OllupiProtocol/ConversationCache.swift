import Foundation
import SQLite3

/// A protected local mirror. Each page is addressed by the exact cursor that
/// produced it, so an interrupted download never implies complete history.
public actor ConversationCache {
    public struct Snapshot: Codable, Sendable {
        public let workspaces: [WorkspaceRow]
        public let threads: [ThreadRow]
        public let selected: String?
        public init(workspaces: [WorkspaceRow], threads: [ThreadRow], selected: String?) {
            self.workspaces = workspaces
            self.threads = threads
            self.selected = selected
        }
    }
    public struct Drafts: Codable, Sendable {
        public let agent: String
        public let threads: [String:String]
        public init(agent: String, threads: [String:String]) {
            self.agent = agent
            self.threads = threads
        }
    }

    private final class Database {
        var handle: OpaquePointer?
        deinit { sqlite3_close(handle) }
    }
    private let database = Database()
    private var db: OpaquePointer? { database.handle }
    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "ConversationCache") }

    public init(key: String, folder: URL? = nil) throws {
        var dir = folder ?? Self.folder
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        #if os(iOS)
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dir.path)
        var properties = URLResourceValues()
        properties.isExcludedFromBackup = true
        try dir.setResourceValues(properties)
        #endif
        let filename = Data(key.utf8).map { String(format: "%02x", $0) }.joined()
        let path = dir.appending(path: filename + ".sqlite").path
        guard sqlite3_open(path, &database.handle) == SQLITE_OK,
              sqlite3_exec(database.handle, """
                PRAGMA busy_timeout=2000;
                CREATE TABLE IF NOT EXISTS cache (
                    kind TEXT NOT NULL, id TEXT NOT NULL, cursor INTEGER NOT NULL,
                    seq INTEGER NOT NULL, value BLOB NOT NULL, idleUpdated REAL, PRIMARY KEY(kind,id,cursor)
                );
                """, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        #if os(iOS)
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: path)
        #endif
    }

    public static func forgetAll() throws {
        let fm = FileManager.default
        for url in [folder, URL.cachesDirectory.appending(path:"ollupi-index-v1.json")] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    private func get<T:Decodable>(_ kind: String, _ id: String = "", _ cursor: Int = 0) -> T? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT value FROM cache WHERE kind=? AND id=? AND cursor=?", -1, &stmt, nil) == SQLITE_OK else { return nil }
        bind(stmt, kind, id, cursor)
        guard sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0))))
    }

    private func bind(_ stmt: OpaquePointer?, _ kind: String, _ id: String, _ cursor: Int) {
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, kind, -1, copy)
        sqlite3_bind_text(stmt, 2, id, -1, copy)
        sqlite3_bind_int64(stmt, 3, Int64(cursor))
    }

    private func put(_ data: some Encodable, kind: String, id: String = "", cursor: Int = 0, seq: Int = 0, idleUpdated: Date? = nil) throws {
        let payload = try JSONEncoder().encode(data)
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, """
            INSERT INTO cache VALUES (?,?,?,?,?,?) ON CONFLICT(kind,id,cursor)
            DO UPDATE SET seq=excluded.seq, value=excluded.value, idleUpdated=excluded.idleUpdated WHERE excluded.seq >= cache.seq
            """, -1, &stmt, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        bind(stmt, kind, id, cursor)
        sqlite3_bind_int64(stmt, 4, Int64(seq))
        if let idleUpdated { sqlite3_bind_double(stmt, 6, idleUpdated.timeIntervalSinceReferenceDate) }
        let ok = payload.withUnsafeBytes { data in
            sqlite3_bind_blob(stmt, 5, data.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard ok == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
    }

    public func snapshot() -> Snapshot? { get("index") }
    public func drafts() -> Drafts? { get("drafts") }
    public func save(_ snapshot: Snapshot) throws { try put(snapshot, kind: "index") }
    public func save(_ drafts: Drafts) throws { try put(drafts, kind: "drafts") }
    public func page(_ id: String, before: Int = 0) -> ThreadPageResult? { get("page", id, before) }

    public func save(_ page: ThreadPageResult, before: Int = 0) throws {
        try put(page, kind: "page", id: page.thread.id, cursor: before, seq: page.seq,
                idleUpdated: page.thread.status == .idle ? page.thread.updatedAt : nil)
    }

    // Validate metadata without decoding message bodies on every foreground transition.
    public func isCurrent(_ row: ThreadRow) -> Bool {
        guard row.status == .idle else { return false }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let query = "SELECT 1 FROM cache WHERE kind='page' AND id=? AND cursor=0 AND idleUpdated=?"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(stmt, 1, row.id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_double(stmt, 2, row.updatedAt.timeIntervalSinceReferenceDate)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    // Only called after a complete sweep of both active and archived lists.
    public func prunePages(keeping ids: Set<String>) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let query = "SELECT DISTINCT id FROM cache WHERE kind='page'"
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { throw CocoaError(.fileReadUnknown) }
        var missing = [String]()
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = String(cString: sqlite3_column_text(stmt, 0))
            if !ids.contains(id) { missing.append(id) }
        }
        for id in missing { try remove(id) }
    }

    public func remove(_ id: String) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "DELETE FROM cache WHERE kind='page' AND id=?", -1, &stmt, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        sqlite3_bind_text(stmt, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw CocoaError(.fileWriteUnknown) }
    }
}
