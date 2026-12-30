import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Merchant detection: watch rbx-storage.db for a merchant's animation being used (merchant_cache.py).
/// Loaded animations stay in memory, so their files are blocked to see every visit.
/// The block is removed when detection stops.
enum MerchantCache {
    static let NAMES = ["Mari", "Jester", "Rin"]
    static let ADDRESS = "/(?:v\\d+/)?sc\\d+/([0-9a-f]{32})"
    // from MerchantLearner: each merchant's asset addresses and file cache keys
    static let ADDRESSES: [String: Set<String>] = [
        "Mari": ["e19e08c3454fe2d8fac8d447434a7c16"],
        "Jester": ["7a41a0002e8294562cd0ac3048386152"],
        "Rin": ["6a3e15a8e4d909486bc445bdb8fe4996"],
    ]
    static let FILES: [String: Set<String>] = [
        "Mari": ["3322c570efc137a477a1e2f04bb39fe7"],
        "Jester": ["1fc3405b9963491cf03fd7b5f89b801b"],
        "Rin": ["25f70ebc3654f26af69047a7d941c859"],
    ]
    /// Blocked by older versions: only ever given back, never blocked again.
    static let OLD_FILES: Set<String> = ["741269bab3f96bb43876567e4cd50ac1", "a8e0b2c3883e429349fa4130714abf8c"]
    static var allFileKeys: Set<String> { FILES.values.reduce(into: Set<String>()) { $0.formUnion($1) } }

    static let LOCAL = Paths.home + "/Library"

    private static func changed(_ path: String) -> Double {
        [path, path + "-wal"].filter { FileManager.default.fileExists(atPath: $0) }
            .map { RobloxLog.stat($0).mtime }.max() ?? 0
    }

    /// This account's rbx-storage.db, the newest if there are several.
    static func dbPath() -> String? {
        let fm = FileManager.default
        var found = ["Roblox/rbx-storage.db", "Application Support/Roblox/rbx-storage.db",
                     "Caches/com.roblox.RobloxPlayer/rbx-storage.db", "Application Support/com.roblox.RobloxPlayer/rbx-storage.db"]
            .map { (LOCAL as NSString).appendingPathComponent($0) }
        for dir in ["Roblox", "Application Support/Roblox"] {
            let base = (LOCAL as NSString).appendingPathComponent(dir)
            for sub in (try? fm.contentsOfDirectory(atPath: base)) ?? [] {
                found.append(((base as NSString).appendingPathComponent(sub) as NSString).appendingPathComponent("rbx-storage.db"))
            }
        }
        var isDir: ObjCBool = false
        let real = Set(found).filter { fm.fileExists(atPath: $0, isDirectory: &isDir) && !isDir.boolValue }
        return real.max { changed($0) < changed($1) }
    }

    static func cacheFound() -> Bool { dbPath() != nil }

    /// The cache files this user can't open.
    static func unreadable(_ path: String) -> [String] {
        var out = [String]()
        for f in [path, path + "-wal", path + "-shm"] where FileManager.default.fileExists(atPath: f) {
            if FileHandle(forReadingAtPath: f) == nil { out.append((f as NSString).lastPathComponent) }
        }
        return out
    }

    // MARK: sqlite

    final class DB {
        let handle: OpaquePointer
        init?(_ path: String, write: Bool, waitMs: Int32? = nil) {
            var db: OpaquePointer?
            let flags = write ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY      // never creates one
            guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let h = db else {
                if let d = db { sqlite3_close(d) }
                return nil
            }
            handle = h
            sqlite3_busy_timeout(h, waitMs ?? (write ? 5000 : 2000))
        }
        deinit { sqlite3_close(handle) }

        var error: String { String(cString: sqlite3_errmsg(handle)) }

        enum Value { case int(Int64), blob(Data) }

        /// Runs `sql`, binding `args`, calling `row` per result row. Returns rows changed.
        @discardableResult
        func run(_ sql: String, _ args: [Value], row: ((OpaquePointer) -> Void)? = nil) throws -> Int {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
                throw MacroError.runtime("sqlite: \(error)")
            }
            defer { sqlite3_finalize(s) }
            for (i, a) in args.enumerated() {
                switch a {
                case .int(let v): sqlite3_bind_int64(s, Int32(i + 1), v)
                case .blob(let d):
                    _ = d.withUnsafeBytes { p in
                        sqlite3_bind_blob(s, Int32(i + 1), p.baseAddress, Int32(d.count), SQLITE_TRANSIENT)
                    }
                }
            }
            while true {
                let rc = sqlite3_step(s)
                if rc == SQLITE_ROW { row?(s); continue }
                if rc == SQLITE_DONE { break }
                throw MacroError.runtime("sqlite: \(error)")
            }
            return Int(sqlite3_changes(handle))
        }

        func exec(_ sql: String) { sqlite3_exec(handle, sql, nil, nil, nil) }
    }

    // MARK: reading while Roblox keeps the file locked

    private static var copies = [String: (folder: String, size: UInt64, mtime: Double)]()     // cache path -> our copy
    private static let copyLock = NSLock()

    static func copied(_ path: String) -> Bool {
        copyLock.lock()
        defer { copyLock.unlock() }
        return copies[path] != nil
    }

    /// A read-only copy, for when Roblox keeps the file locked. The big file is copied only when it changes.
    private static func copy(_ path: String, fresh: Bool) throws -> String {
        copyLock.lock()
        defer { copyLock.unlock() }
        let fm = FileManager.default
        var c = copies[path] ?? (NSTemporaryDirectory() + "mmacro-cache-" + UUID().uuidString, 0, -1)
        try fm.createDirectory(atPath: c.folder, withIntermediateDirectories: true)
        let to = (c.folder as NSString).appendingPathComponent("rbx-storage.db")
        let st = RobloxLog.stat(path)
        if fresh || c.size != st.size || c.mtime != st.mtime {
            try? fm.removeItem(atPath: to)
            try fm.copyItem(atPath: path, toPath: to)
            (c.size, c.mtime) = (st.size, st.mtime)
        }
        copies[path] = c
        for end in ["-wal", "-shm"] { try? fm.removeItem(atPath: to + end) }
        if fm.fileExists(atPath: path + "-wal") { try fm.copyItem(atPath: path + "-wal", toPath: to + "-wal") }
        return to
    }

    /// Our copies are thrown away when MMacro quits.
    static func dropCopies() {
        copyLock.lock()
        defer { copyLock.unlock() }
        for c in copies.values { try? FileManager.default.removeItem(atPath: c.folder) }
        copies = [:]
    }

    /// Every row of a read, through a copy when Roblox has the file locked.
    private static func query(_ path: String, _ sql: String, _ args: [DB.Value], _ row: @escaping (OpaquePointer) -> Void) throws {
        func go(_ at: String, _ waitMs: Int32) throws {
            guard let db = DB(at, write: false, waitMs: waitMs) else { throw MacroError.runtime("could not open \(at)") }
            try db.run(sql, args, row: row)
        }
        do { return try go(path, copied(path) ? 0 : 2000) } catch {
            if !"\(error)".contains("locked") { throw error }
        }
        do { try go(try copy(path, fresh: false), 2000) } catch {
            try go(try copy(path, fresh: true), 2000)        // copied while Roblox wrote: copy it all again
        }
    }

    static func blob(_ s: OpaquePointer, _ col: Int32) -> Data? {
        guard let p = sqlite3_column_blob(s, col) else { return nil }
        return Data(bytes: p, count: Int(sqlite3_column_bytes(s, col)))
    }

    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    static func bytes(_ hex: String) -> Data {
        var out = Data()
        var it = hex.makeIterator()
        while let a = it.next(), let b = it.next() {
            if let v = UInt8(String([a, b]), radix: 16) { out.append(v) }
        }
        return out
    }

    /// [(address, atime ms)] of asset rows used after since_ms.
    static func touched(_ sinceMs: Int64, _ pathIn: String? = nil) throws -> [(String, Int64)] {
        guard let path = pathIn ?? dbPath(), FileManager.default.fileExists(atPath: path) else { return [] }
        var out = [(String, Int64)]()
        // +category makes sqlite use the atime index
        try query(path, "SELECT content, atime FROM files WHERE +category = 11 AND atime > ?", [.int(sinceMs)]) { s in
            guard let content = blob(s, 0) else { return }
            let latin = String(data: content, encoding: .isoLatin1) ?? ""
            if let m = Re.search(ADDRESS, latin), let a = m[1] { out.append((a, sqlite3_column_int64(s, 1))) }
        }
        return out
    }

    // MARK: XXH32 with Roblox's cache seed

    private static let P1: UInt32 = 0x9E37_79B1, P2: UInt32 = 0x85EB_CA77, P3: UInt32 = 0xC2B2_AE3D
    private static let P4: UInt32 = 0x27D4_EB2F, P5: UInt32 = 0x1656_67B1

    @inline(__always) private static func rotl(_ x: UInt32, _ r: UInt32) -> UInt32 { (x << r) | (x >> (32 - r)) }

    private static func u32(_ d: [UInt8], _ i: Int) -> UInt32 {
        UInt32(d[i]) | (UInt32(d[i + 1]) << 8) | (UInt32(d[i + 2]) << 16) | (UInt32(d[i + 3]) << 24)
    }

    static func xxh32(_ data: Data, seed: UInt32 = 0x00C4_E564) -> UInt32 {
        let d = [UInt8](data)
        let n = d.count
        var i = 0
        var h: UInt32
        if n >= 16 {
            var v = [seed &+ P1 &+ P2, seed &+ P2, seed, seed &- P1]
            let lanes = (n / 16) * 4
            var j = 0
            while j < lanes {
                for k in 0..<4 {
                    v[k] = rotl(v[k] &+ u32(d, (j + k) * 4) &* P2, 13) &* P1
                }
                j += 4
            }
            i = lanes * 4
            h = rotl(v[0], 1) &+ rotl(v[1], 7) &+ rotl(v[2], 12) &+ rotl(v[3], 18)
        } else {
            h = seed &+ P5
        }
        h = h &+ UInt32(truncatingIfNeeded: n)
        while i + 4 <= n {
            h = rotl(h &+ u32(d, i) &* P3, 17) &* P4
            i += 4
        }
        while i < n {
            h = rotl(h &+ UInt32(d[i]) &* P5, 11) &* P1
            i += 1
        }
        h ^= h >> 15
        h = h &* P2
        h ^= h >> 13
        h = h &* P3
        return h ^ (h >> 16)
    }

    private static func le(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }

    /// A cache record the way Roblox writes a download.
    static func record(_ body: Data) -> Data {
        var out = Data("RBXH".utf8)
        out.append(le(2)); out.append(le(0)); out.append(0)
        for v in [200, 0, 0, UInt32(body.count), body.isEmpty ? 0 : xxh32(body), 0] as [UInt32] { out.append(le(v)) }
        out.append(body)
        return out
    }

    // valid checksums but not an animation, so it fails to load
    static let BLOCKED = record(Data("MMacro: this merchant animation is blocked so every visit is seen\n".utf8))

    /// [key: (last used atime ms, 1 if it holds our block record else 0)].
    static func reads(_ keys: Set<String>, _ path: String?) throws -> [String: (Int64, Int)] {
        guard !keys.isEmpty, let path = path, FileManager.default.fileExists(atPath: path) else { return [:] }
        let ids = keys.sorted().map { bytes($0) }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        var out = [String: (Int64, Int)]()
        try query(path, "SELECT id, atime, content = ? FROM files WHERE id IN (\(marks))",
                   [DB.Value.blob(BLOCKED)] + ids.map { DB.Value.blob($0) }) { s in
            guard let id = blob(s, 0) else { return }
            out[hex(id)] = (sqlite3_column_int64(s, 1), Int(sqlite3_column_int64(s, 2)))
        }
        return out
    }

    /// Swap these files for the block record. Returns [key: last real read in ms, or nil if it wasn't cached].
    static func block(_ keys: Set<String>, _ path: String?) throws -> [String: Int64?] {
        guard !keys.isEmpty, let path = path, FileManager.default.fileExists(atPath: path) else { return [:] }
        let nowRead = try reads(keys, path)
        let todo = keys.sorted().filter { (nowRead[$0]?.1 ?? 0) != 1 }
        if todo.isEmpty || copied(path) { return [:] }      // locked by Roblox, so no block (seen by address only)
        guard let db = DB(path, write: true) else { throw MacroError.runtime("could not open \(path) to write") }
        var wrote = [String: Int64?]()
        for key in todo {
            let k = bytes(key)
            // keep its atime, so any later stamp is Roblox reading it
            let changed = try db.run("UPDATE files SET content = ?, size = ? WHERE id = ? AND category = 10",
                                     [.blob(BLOCKED), .int(Int64(BLOCKED.count)), .blob(k)])
            if changed > 0 {
                wrote[key] = .some(nowRead[key]?.0)
            } else if nowRead[key] == nil {
                let now = Int64(wall() * 1000)
                try db.run("INSERT INTO files (id, content, size, hits, atime, category, score, ttl) VALUES (?, ?, ?, 0, ?, 10, ?, 0)",
                           [.blob(k), .blob(BLOCKED), .int(Int64(BLOCKED.count)), .int(now), .int(now)])
                wrote[key] = .some(nil)
            } else {
                continue                    // some other kind of row under this key, leave it
            }
            // drop the old file on disk, the row holds the content now
            let file = (((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent("rbx-storage")
                        as NSString).appendingPathComponent("\(key.prefix(2))/\(key)")
            try? FileManager.default.removeItem(atPath: file)
        }
        return wrote
    }

    /// Remove our block records (Roblox re-downloads the real ones). Returns how many.
    static func unblock(_ keys: Set<String>, _ path: String?) throws -> Int {
        guard !keys.isEmpty, let path = path, FileManager.default.fileExists(atPath: path) else { return 0 }
        guard let db = DB(path, write: true, waitMs: copied(path) ? 0 : 5000) else {
            throw MacroError.runtime("could not open \(path) to write")
        }
        let ids = keys.sorted().map { bytes($0) }
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        do {
            return try db.run("DELETE FROM files WHERE content = ? AND id IN (\(marks))",
                              [DB.Value.blob(BLOCKED)] + ids.map { DB.Value.blob($0) })
        } catch {
            if !"\(error)".contains("locked") { throw error }
            return 0                                         // locked by Roblox: taken out next time it's free
        }
    }

    /// Watches the cache for merchants that just came.
    final class Tracker {
        let path: String?                       // nil = find it ourselves
        private var found: String?
        private var foundAt = -1e9
        var since: Int64
        var fileRead = [String: (Int64, Int)]() // blocked file key -> (last read, holds our block)
        var ours = Set<String>()                // file keys holding a block record right now
        let lock = NSLock()

        init(path: String? = nil, nowMs: Int64? = nil) {
            self.path = path
            since = nowMs ?? Int64(wall() * 1000)
        }

        func cache() -> String? {
            if let p = path { return p }
            if found == nil || mono() - foundAt > 60 || !FileManager.default.fileExists(atPath: found!) {
                found = MerchantCache.dbPath()
                foundAt = mono()
            }
            return found
        }

        /// Just written, so their next stamp is a baseline, not a visit.
        func forget(_ keys: [String]) {
            lock.lock()
            for k in keys { fileRead[k] = nil }
            lock.unlock()
        }

        /// Merchants seen since the last look, by learned address or by a blocked file read again.
        func poll(known: [String: Set<String>]? = nil, files: [String: Set<String>]? = nil) throws -> [String] {
            let p = cache()
            var rows = [(String, Int64)]()
            if p != nil { rows = try MerchantCache.touched(since, p) }
            let knownMap = known ?? MerchantCache.ADDRESSES
            let fileMap = files ?? MerchantCache.FILES
            let keys = fileMap.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            var read = [String: (Int64, Int)]()
            if p != nil { read = try MerchantCache.reads(keys, p) }
            var came = Set<String>()
            lock.lock()
            defer { lock.unlock() }
            let ahead = Int64(wall() * 1000) + 60000     // stamped while the Mac's clock ran ahead: would hide later visits
            for (address, atime) in rows where atime <= ahead {
                since = max(since, atime)
                for (n, addresses) in knownMap where addresses.contains(address) { came.insert(n) }
            }
            for (key, value) in read {
                // our block read again; a file put back isn't
                if let was = fileRead[key], was.1 != 0, value.1 != 0, value.0 > was.0 {
                    for (n, ks) in fileMap where ks.contains(key) { came.insert(n) }
                }
            }
            fileRead = read
            ours = Set(read.filter { $0.value.1 != 0 }.keys)
            return came.sorted()
        }
    }
}
