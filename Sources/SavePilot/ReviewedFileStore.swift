import Darwin
import Foundation
import SQLite3

struct ContentRevision: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init?(_ url: URL) {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        self.init(info)
    }

    fileprivate init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }

    var key: String {
        "\(device):\(inode):\(size):\(modifiedSeconds):\(modifiedNanoseconds):\(changedSeconds):\(changedNanoseconds)"
    }
}

/// A receipt describes the version the user finished reviewing at its actual
/// path. A changed or replaced file is immediately eligible for another review.
final class ReviewedFileStore {
    private var db: OpaquePointer?
    private var lookup: OpaquePointer?
    private var lastResort: [String: String] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init() {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SavePilot", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch { return }
        guard sqlite3_open(directory.appendingPathComponent("reviewed-files.sqlite3").path, &db) == SQLITE_OK else {
            sqlite3_close(db)
            db = nil
            return
        }
        sqlite3_busy_timeout(db, 1000)
        let schema = "CREATE TABLE IF NOT EXISTS receipts(path TEXT PRIMARY KEY, revision TEXT NOT NULL) WITHOUT ROWID"
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, "SELECT revision FROM receipts WHERE path = ?", -1, &lookup, nil) == SQLITE_OK
        else {
            sqlite3_close(db)
            db = nil
            return
        }
    }

    deinit {
        sqlite3_finalize(lookup)
        sqlite3_close(db)
    }

    func contains(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        if let key = lastResort[path] { return key == ContentRevision(url)?.key }
        guard let lookup else { return false }
        sqlite3_reset(lookup)
        defer { sqlite3_reset(lookup) }
        guard sqlite3_bind_text(lookup, 1, path, -1, Self.transient) == SQLITE_OK,
              sqlite3_step(lookup) == SQLITE_ROW, let text = sqlite3_column_text(lookup, 0)
        else { return false }
        return String(cString: text) == ContentRevision(url)?.key
    }

    @discardableResult
    func record(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard let revision = ContentRevision(url) else { return false }
        let saved = execute("INSERT OR REPLACE INTO receipts(path, revision) VALUES (?, ?)", path, revision.key)
        lastResort[path] = saved ? nil : revision.key
        return saved
    }

    func forget(_ url: URL) {
        let path = url.standardizedFileURL.path
        lastResort[path] = nil
        _ = execute("DELETE FROM receipts WHERE path = ?", path)
    }

    func relocateChildren(from source: URL, to destination: URL) {
        let oldPrefix = source.standardizedFileURL.path + "/"
        let newPrefix = destination.standardizedFileURL.path + "/"
        guard oldPrefix != newPrefix else { return }
        // Transfer existing child receipts only. Untouched children retain
        // their own revisions when a parent folder is renamed on the volume.
        let sql = """
            UPDATE OR REPLACE receipts SET path = ?1 || substr(path, length(?2) + 1)
            WHERE substr(path, 1, length(?2)) = ?2
            """
        _ = execute(sql, newPrefix, oldPrefix)
        for (path, revision) in lastResort where path.hasPrefix(oldPrefix) {
            lastResort[newPrefix + String(path.dropFirst(oldPrefix.count))] = revision
            lastResort[path] = nil
        }
    }

    func importLegacyMoves(_ history: [MoveRecord]) {
        // Old move records name the collision-resolved destination. Keep and
        // reject events contain no version or unambiguous original path.
        for move in history {
            let url = URL(fileURLWithPath: move.destinationPath)
            var info = stat()
            guard lstat(url.path, &info) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG || (info.st_mode & S_IFMT) == S_IFDIR,
                  info.st_birthtimespec.tv_sec > 0 else { continue }
            let movedAt = move.movedAt.timeIntervalSince1970
            let lastChange = Double(info.st_ctimespec.tv_sec) + Double(info.st_ctimespec.tv_nsec) * 1e-9
            let lastWrite = Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) * 1e-9
            let birth = Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) * 1e-9
            // A rename updates inode change time. Require a near-contemporaneous
            // timestamp as well as an unchanged file since the recorded move.
            guard (0...2).contains(movedAt - lastChange), lastWrite <= movedAt, birth <= movedAt else { continue }
            let revision = ContentRevision(info)
            _ = execute("INSERT OR IGNORE INTO receipts(path, revision) VALUES (?, ?)",
                        url.standardizedFileURL.path, revision.key)
        }
    }

    private func execute(_ sql: String, _ parameters: String...) -> Bool {
        var statement: OpaquePointer?
        guard let db, sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(statement) }
        for (index, value) in parameters.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, Self.transient) == SQLITE_OK else { return false }
        }
        return sqlite3_step(statement) == SQLITE_DONE
    }
}
