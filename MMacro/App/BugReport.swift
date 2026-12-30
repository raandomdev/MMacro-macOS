import AppKit

/// Report a bug: a zip of your words, the log's end and the settings, with links, keys and names taken out (bugreport.py).
/// Saved on this Mac only. The Windows app can send it to its developer's server; this is a port, so it never does.
enum BugReport {
    static var FOLDER: String { Paths.inApp("bug reports") }
    static let LOG_TAIL = 2 << 20                   // last 2 MB of the log
    static let MIN = 20, MAX = 4000
    static let HIDDEN = "(hidden)"
    static let SECRET_KEY = "pw|pass|pin|webhook|hook|server|link|url|cookie|token|secret|ping|user|account|owner|^bot_alerts$"
    static let SECRET_TEXT = "https?://\\S+|discord(?:app)?\\.gg/\\S+|roblox\\.com/\\S+|roblox(?:-player)?:\\S+|_\\|WARNING[^\\s\"']*"
        + "|[\\w+/=-]{40,}|[\\w-]{20,}\\.[\\w-]{6,}\\.[\\w-]{20,}"

    /// Links, long keys, the home folder and your user name taken out.
    static func clean(_ text: String) -> String {
        var s = text.replacingOccurrences(of: Paths.home, with: "~", options: .caseInsensitive)
        s = Re.sub(SECRET_TEXT, HIDDEN, s, i: true)
        for name in [NSUserName(), NSFullUserName()] where name.count >= 3 {
            s = Re.sub("(?<!\\w)" + NSRegularExpression.escapedPattern(for: name) + "(?!\\w)", "(user)", s, i: true)
        }
        return s
    }

    /// Settings as they are, but secret-looking keys keep only whether they are set.
    static func clean(_ v: Any, key: String = "") -> Any {
        let bool = jsonKind(v) == jsonKind(true)
        if !key.isEmpty && !bool && Re.search(SECRET_KEY, key, i: true) != nil {
            let empty = (v as? String)?.isEmpty ?? (v as? [Any])?.isEmpty ?? (v as? [String: Any])?.isEmpty ?? ((v as? NSNumber)?.doubleValue == 0)
            return empty ? v : HIDDEN
        }
        if let d = v as? [String: Any] { return Dictionary(uniqueKeysWithValues: d.map { ($0.key, clean($0.value, key: $0.key)) }) }
        if let a = v as? [Any] { return a.map { clean($0) } }
        if let s = v as? String { return clean(s) }
        return v
    }

    /// Save the zip and return its path. Throws with a reason you can read.
    static func make(_ wrong0: String, facts: String) throws -> String {
        let wrong = wrong0.trimmed
        if wrong.count < MIN { throw MacroError.runtime("Describe the problem in at least \(MIN) characters") }
        if wrong.count > MAX { throw MacroError.runtime("Use under \(MAX) characters") }
        let fm = FileManager.default
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmmss"
        let name = "MMacro Mac port bug report " + f.string(from: Date())
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent(name)
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: dir) }
        try fm.createDirectory(atPath: FOLDER, withIntermediateDirectories: true)
        let inDir = { (n: String) in URL(fileURLWithPath: (dir as NSString).appendingPathComponent(n)) }
        try Data(clean("What went wrong:\n\(wrong)\n\nMMacro for Mac (Swift port) \(facts)\nMade \(f.string(from: Date()))\n").utf8).write(to: inDir("report.txt"))
        let settings = clean(Settings.load() as Any)
        try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys]).write(to: inDir("settings.json"))
        if let h = FileHandle(forReadingAtPath: Paths.logFile) {
            defer { try? h.close() }
            let size = (try? h.seekToEnd()) ?? 0
            try? h.seek(toOffset: size > UInt64(LOG_TAIL) ? size - UInt64(LOG_TAIL) : 0)
            let log = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
            try Data(clean(log).utf8).write(to: inDir("logs.txt"))
        }
        let zip = (FOLDER as NSString).appendingPathComponent(name + ".zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", dir, zip]
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 || !fm.fileExists(atPath: zip) { throw MacroError.runtime("Could not save the report") }
        return zip
    }
}
