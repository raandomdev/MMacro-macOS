import Foundation

/// Roblox's client log: biome and aura from the game's BloxstrapRPC lines, joins and drops.
/// On a Mac the logs are in ~/Library/Logs/Roblox.
enum RobloxLog {
    static let LOG_DIR = (Paths.home as NSString).appendingPathComponent("Library/Logs/Roblox")
    static let RPC_MARKER = "[BloxstrapRPC]"

    /// The data of a presence line from the log, or nil.
    static func presence(_ line: String) -> [String: Any]? {
        guard let at = line.range(of: RPC_MARKER) else { return nil }
        guard let payload = rawDecodeObject(line[at.upperBound...]),
              payload["command"] as? String == "SetRichPresence" else { return nil }
        return payload["data"] as? [String: Any] ?? [:]
    }

    static func biome(_ line: String) -> String? {
        guard let data = presence(line) else { return nil }
        let name = (data["largeImage"] as? [String: Any])?["hoverText"] as? String
        if let n = name?.trimmed, !n.isEmpty { return n }
        return nil
    }

    /// The equipped aura (`Equipped "X"` or bare `Equipped _None_`), or nil.
    static func aura(_ line: String) -> String? {
        guard let data = presence(line), let state = data["state"] as? String,
              let m = Re.match("\\s*Equipped\\s+(?:\"(.*)\"|(\\S+))\\s*$", state) else { return nil }
        return m[1] ?? m[2]
    }

    /// Epoch seconds from the line's leading timestamp, or nil.
    static func time(_ line: String) -> Double? {
        let s = line.prefixed(24)
        guard let m = Re.fullmatch("(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})\\.(\\d{1,6})Z", s) else { return nil }
        var c = DateComponents()
        c.year = Int(m[1] ?? ""); c.month = Int(m[2] ?? ""); c.day = Int(m[3] ?? "")
        c.hour = Int(m[4] ?? ""); c.minute = Int(m[5] ?? ""); c.second = Int(m[6] ?? "")
        c.timeZone = TimeZone(identifier: "UTC")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        guard let d = cal.date(from: c) else { return nil }
        let frac = Double("0." + (m[7] ?? "0")) ?? 0
        return d.timeIntervalSince1970 + frac
    }

    // MARK: files

    struct Stat { let size: UInt64; let mtime: Double; let ctime: Double }

    static func stat(_ path: String) -> Stat {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path) else { return Stat(size: 0, mtime: 0, ctime: 0) }
        return Stat(size: (a[.size] as? NSNumber)?.uint64Value ?? 0,
                    mtime: (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0,
                    ctime: (a[.creationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }

    static let TRAY_MARK = Data("AppState/TrayMode".utf8)     // a launcher-only log (Windows' tray icon)
    static let GAME_MARK = Data("! Joining game".utf8)
    private static var tray = [String: Int]()                 // path -> -1 (game log) or bytes searched so far
    private static let trayLock = NSLock()

    /// A launcher-only log with no game in it yet?
    static func trayLog(_ path: String) -> Bool {
        trayLock.lock()
        defer { trayLock.unlock() }
        var seen = tray[path]
        if seen == -1 { return false }
        guard let h = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? h.close() }
        if seen == nil {
            let head = (try? h.read(upToCount: 8192)) ?? Data()
            if head.range(of: TRAY_MARK) == nil {
                if head.count == 8192 { tray[path] = -1 }
                return false
            }
            seen = 0
        }
        try? h.seek(toOffset: UInt64(max(0, (seen ?? 0) - GAME_MARK.count)))
        var carry = Data()
        while let chunk = try? h.read(upToCount: Watch.CHUNK), !chunk.isEmpty {     // pieces, not the whole log
            let data = carry + chunk
            if data.range(of: GAME_MARK) != nil {
                tray[path] = -1
                return false
            }
            carry = data.suffix(GAME_MARK.count)          // a mark split across two pieces
        }
        tray[path] = Int((try? h.offset()) ?? 0)
        return true
    }

    static func logDirs(_ logDir: String = LOG_DIR) -> [String] { [logDir] }

    /// Game client logs, newest first. A log stamped ahead of the clock goes last.
    static func playerLogs(_ logDir: String = LOG_DIR) -> [String] {
        var found = [(Double, String)]()
        for d in logDirs(logDir) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
            for n in names where n.hasSuffix(".log") && n.contains("_Player_") && !n.contains("CrashHandler") {
                let p = (d as NSString).appendingPathComponent(n)
                found.append((stat(p).mtime, p))
            }
        }
        let ahead = wall() + 60
        return found.map { ($0.0 < ahead ? $0.0 : 0, $0.1) }.sorted { $0.0 > $1.0 }.map { $0.1 }.filter { !trayLog($0) }
    }

    static func newest(_ logDir: String = LOG_DIR) -> String? { playerLogs(logDir).first }

    static let STUB_QUIET_S = 10.0           // quiet this long = dead (a launch stub handed off)

    private static var joinedLogs = [String: Int]()           // path -> -1 (joined a game) or bytes searched so far
    private static let joinedLock = NSLock()

    /// Has this log ever joined a game? Read once in 1 MB pieces; later calls only read what was added.
    static func joinedLog(_ path: String) -> Bool {
        joinedLock.lock()
        defer { joinedLock.unlock() }
        let seen = joinedLogs[path] ?? 0
        if seen == -1 { return true }
        guard let h = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? h.close() }
        let marks = Watch.JOINED.map { Data($0.utf8) }
        let overlap = marks.map { $0.count }.max() ?? 0
        try? h.seek(toOffset: UInt64(max(0, seen - overlap)))
        var carry = Data()
        while true {
            let found: Bool? = autoreleasepool {
                guard let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty else { return nil }
                let data = carry + chunk
                if marks.contains(where: { data.range(of: $0) != nil }) { return true }
                carry = data.suffix(overlap)                 // a mark split across two pieces
                return false
            }
            if found == true {
                joinedLogs[path] = -1
                return true
            }
            if found == nil { break }
        }
        joinedLogs[path] = Int((try? h.offset()) ?? 0)
        return false
    }

    /// Switch to `latest`? A log born later wins unless ours joined a game and the new one hasn't (a launcher stub);
    /// a log that never joined is left once it goes quiet.
    static func movedOn(_ latest: String?, _ path: String?, joined joinedIn: Bool = false) -> Bool {
        guard let latest = latest, latest != path else { return false }
        guard let path = path, FileManager.default.fileExists(atPath: path) else { return true }
        let joined = joinedIn || joinedLog(path)
        if stat(latest).ctime > stat(path).ctime { return !joined || joinedLog(latest) }
        return !joined && wall() - stat(path).mtime > STUB_QUIET_S
    }

    /// New lines from the newest client log; nil on an idle poll. Old content is skipped.
    static func follow(stop: () -> Bool, logDir: String = LOG_DIR, poll: Double = 1.0, each: (String?) -> Void) {
        var path: String?
        var handle: FileHandle?
        var pending = Data()
        var looked = -1e9
        let began = wall()
        var sizes = [String: UInt64]()
        defer { try? handle?.close() }
        while !stop() {
            if handle == nil || mono() - looked > 2.0 {
                looked = mono()
                let logs = playerLogs(logDir)
                let latest = logs.first
                if movedOn(latest, path), let latest = latest, let new = FileHandle(forReadingAtPath: latest) {
                    try? handle?.close()
                    path = latest
                    handle = new
                    pending = Data()
                    let st = stat(latest)
                    let start: UInt64
                    if let s = sizes[latest] {
                        start = min(s, st.size)                       // seen before: pick up where we left off
                    } else {
                        start = st.ctime < began ? st.size : 0        // new since we started: read it all
                    }
                    try? new.seek(toOffset: start)
                }
                sizes = [:]
                for n in logs { sizes[n] = stat(n).size }
            }
            var line: String?
            if let h = handle {
                if pending.firstIndex(of: 0x0A) == nil, let more = try? h.read(upToCount: 1 << 16), !more.isEmpty {
                    pending.append(more)
                }
                if let nl = pending.firstIndex(of: 0x0A) {
                    let bytes = pending[pending.startIndex..<nl]
                    line = String(decoding: bytes, as: UTF8.self) + "\n"
                    pending = Data(pending[(nl + 1)...])
                }
            }
            autoreleasepool { each(line) }              // this thread never drains a pool on its own
            if line == nil { rest(poll) }
        }
    }
}

/// Follows the newest client log. `state` is "joined", "lost" or nil.
final class Watch {
    static let QUIET_S = 300.0               // no new log line for this long: frozen
    static let LOST = ["Lost connection with reason", "Client has been disconnected with reason",
                       "Disconnection Notification", "ID_CONNECTION_LOST", "leaveUGCGameInternal"]
    static let JOINED = ["Connection accepted from", "Replicator created for player"]
    static let KICKED = "disconnect reason to (?!285\\b|273\\b)2\\d\\d\\b"   // 278 = idle; not 285 = you left, 273 = signed in elsewhere
    static let GAME_OUTPUT = "[FLog::Creator"
    static let FROZEN = "frozen"
    static let ASKED = "rejoin asked from Discord"     // closes Roblox and reopens, no wait

    static func lostLine(_ line: String) -> Bool {
        LOST.contains { line.contains($0) } || (line.contains("disconnect reason to") && Re.search(KICKED, line) != nil)
    }

    let logDir: String
    var path: String?
    var pos: UInt64 = 0
    var tail = Data()                         // bytes after the last whole line, read next time
    static let CHUNK = 1 << 20                // logs run to tens of MB: read in pieces, not all at once
    var state: String?
    var why = ""
    var aura: String?                         // last aura the log reported
    var inMenu = false                        // on the title screen
    var menuAt = 0.0                          // when the log last said so
    var fresh = mono()                        // when the log last grew
    var dropped: String?                      // a drop since trouble() last asked, even if it came back
    var joined = false                        // this log has joined a game
    private var grew = false                  // written to while watched: only then can quiet mean frozen
    private(set) var toldIdle = false
    private let lock = NSRecursiveLock()      // polled from two threads

    init(logDir: String? = nil) {
        self.logDir = logDir ?? RobloxLog.LOG_DIR
    }

    static func lostReason(_ line: String) -> String {
        let s = line.trimmed
        let m = Re.search("reason(?:\\s+to)?\\s*:?\\s*(.+)$", s, i: true)
        return (m?[1] ?? s).suffixed(120)
    }

    @discardableResult
    func poll(_ now: Double? = nil) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return pollLocked(now ?? wall())
    }

    private func pollLocked(_ now: Double) -> String? {
        guard let newest = RobloxLog.newest(logDir) else { return state }
        var old = false
        if RobloxLog.movedOn(newest, path, joined: joined) {
            if path != nil { dropped = "the client started again" }
            old = path == nil                    // first log: old drops are history
            path = newest
            pos = 0
            tail = Data()
            state = nil
            why = ""
            aura = nil
            inMenu = false
            joined = false
            fresh = mono()
            grew = false
            toldIdle = false
        }
        guard let path = path else { return state }
        let size = RobloxLog.stat(path).size
        if size < pos { pos = 0; tail = Data() }
        if size > pos, let h = FileHandle(forReadingAtPath: path) {
            defer { try? h.close() }
            try? h.seek(toOffset: pos)
            grew = grew || pos > 0
            fresh = mono()
            while true {
                let more: Bool = autoreleasepool {
                    guard let chunk = try? h.read(upToCount: Watch.CHUNK), !chunk.isEmpty else { return false }
                    pos += UInt64(chunk.count)
                    var data = tail
                    data.append(chunk)
                    // only whole lines: a cut multi-byte character or line waits for the next piece
                    guard let nl = data.lastIndex(of: 0x0A) else {
                        tail = data
                        return true
                    }
                    tail = Data(data[data.index(after: nl)...])
                    let text = String(decoding: data[data.startIndex..<nl], as: UTF8.self)
                    for line in text.split(separator: "\n", omittingEmptySubsequences: false) { take(String(line), now, old) }
                    return true
                }
                if !more { break }
            }
        }
        return state
    }

    /// One log line's news: aura, title screen, a drop or a join.
    private func take(_ line: String, _ now: Double, _ old: Bool) {
        if line.contains(RobloxLog.RPC_MARKER) {
            let a = RobloxLog.aura(line)
            if a != nil {                         // _None_ too: in game, nothing equipped
                inMenu = false
            } else if line.contains("In Main Menu") {
                inMenu = true
                menuAt = RobloxLog.time(line) ?? now
            }
            if let a = a, a != aura { aura = a }
        }
        if line.contains(Watch.GAME_OUTPUT) { return }      // the game's own log lines, skip
        if Watch.lostLine(line) {
            if state != "lost" { state = "lost"; why = Watch.lostReason(line) }
            if !old { dropped = why }
        } else if Watch.JOINED.contains(where: { line.contains($0) }) {
            state = "joined"
            why = ""
            joined = true
        }
    }

    func quietFor() -> Double { mono() - fresh }

    /// Why the client needs rejoining, or nil.
    func trouble(quietS: Double? = nil, checkProcess: Bool = true) -> String? {
        let quiet = quietS ?? Watch.QUIET_S
        if checkProcess && Roblox.gone() { return "Roblox is not running" }
        if checkProcess && Roblox.hung() {
            return "\(Watch.FROZEN): Roblox not responding for \(Int(Roblox.HUNG_S)) s"
        }
        if poll() == "lost" {
            dropped = nil
            return "disconnected (\(why))"
        }
        if let d = dropped {                      // dropped and back between polls still counts
            dropped = nil
            return "disconnected (\(d)) and came back by itself"
        }
        if let p = path, quietFor() > quiet {
            if grew && RobloxLog.newest(logDir) == p {      // no other log written since: the game is stuck
                return "\(Watch.FROZEN): no new Roblox log lines for \(Int(quiet) / 60) minutes"
            }
            if !toldIdle {                        // some clients never write a log, so this is not a freeze
                toldIdle = true
                say("WARN roblox_log_not_written file=\"\((p as NSString).lastPathComponent)\" "
                    + "last_write_s=\(Int(wall() - RobloxLog.stat(p).mtime)) action=not_frozen")
            }
        }
        return nil
    }
}
