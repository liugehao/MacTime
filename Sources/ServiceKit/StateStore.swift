import Foundation
import CSQLite
import TimeCore
import Darwin

public final class StateStore {
    private var db: OpaquePointer?
    public let url: URL
    public init(directory: URL, requireRoot: Bool = false) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var st = stat()
        guard lstat(directory.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR,
              st.st_uid == (requireRoot ? 0 : getuid()), st.st_mode & 0o022 == 0 else {
            throw CoreError.invalid("数据目录所有者或权限不安全，拒绝启动")
        }
        url = directory.appendingPathComponent("state.sqlite")
        if lstat(url.path, &st) == 0 {
            guard st.st_mode & S_IFMT == S_IFREG, st.st_uid == (requireRoot ? 0 : getuid()), st.st_mode & 0o022 == 0 else { throw CoreError.invalid("数据文件权限不安全") }
        }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw CoreError.invalid("无法打开使用记录") }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try execute("PRAGMA journal_mode=WAL; PRAGMA synchronous=FULL; PRAGMA busy_timeout=3000;")
        try execute("CREATE TABLE IF NOT EXISTS snapshots (id INTEGER PRIMARY KEY, payload BLOB NOT NULL);")
    }
    deinit { sqlite3_close(db) }
    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CoreError.invalid("使用记录写入失败，请检查磁盘与权限") }
    }
    public func load() throws -> Snapshot {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT payload FROM snapshots WHERE id=1", -1, &statement, nil) == SQLITE_OK else { throw CoreError.invalid("记录结构无法读取") }
        defer { sqlite3_finalize(statement) }
        let code = sqlite3_step(statement)
        if code == SQLITE_DONE { return Snapshot() }
        guard code == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { throw CoreError.invalid("使用记录已损坏，请由管理员恢复备份") }
        let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
        let snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        guard snapshot.version == 1 else { throw CoreError.invalid("数据版本不兼容") }
        try snapshot.configuration.validate()
        return snapshot
    }
    /// Current and previous snapshots are committed together. A failed commit never looks successful.
    public func save(_ snapshot: Snapshot) throws {
        let data = try JSONEncoder().encode(snapshot)
        try execute("BEGIN IMMEDIATE")
        do {
            try execute("INSERT OR REPLACE INTO snapshots(id,payload) SELECT 2,payload FROM snapshots WHERE id=1")
            var s: OpaquePointer?
            guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO snapshots(id,payload) VALUES(1,?)", -1, &s, nil) == SQLITE_OK else { throw CoreError.invalid("保存失败") }
            defer { sqlite3_finalize(s) }
            let result = data.withUnsafeBytes { buffer -> Int32 in
                sqlite3_bind_blob(s, 1, buffer.baseAddress, Int32(buffer.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                return sqlite3_step(s)
            }
            guard result == SQLITE_DONE else { throw CoreError.invalid("保存失败") }
            try execute("COMMIT")
        } catch { try? execute("ROLLBACK"); throw error }
    }
}
