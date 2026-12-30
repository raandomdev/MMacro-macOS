import Foundation

// MARK: - time

/// Monotonic seconds (Python's time.monotonic / perf_counter).
@inline(__always) func mono() -> Double { ProcessInfo.processInfo.systemUptime }

/// Wall clock, epoch seconds (Python's time.time).
@inline(__always) func wall() -> Double { Date().timeIntervalSince1970 }

/// Blocking sleep (Python's time.sleep).
func rest(_ seconds: Double) {
    if seconds > 0 { Thread.sleep(forTimeInterval: seconds) }
}

func runInBackground(_ name: String = "mmacro", _ work: @escaping () -> Void) {
    let t = Thread(block: work)
    t.name = name
    t.qualityOfService = .userInitiated
    t.start()
}

/// Runs on the main thread and waits for it (or runs straight away when already there).
func onMain<T>(_ work: () -> T) -> T {
    if Thread.isMainThread { return work() }
    return DispatchQueue.main.sync(execute: work)
}

/// On the main thread, without waiting for it.
func onMainLater(_ work: @escaping () -> Void) { DispatchQueue.main.async(execute: DispatchWorkItem(block: work)) }

enum MacroError: Error, CustomStringConvertible {
    case runtime(String)
    var description: String {
        switch self { case .runtime(let s): return s }
    }
}

// MARK: - strings

extension String {
    /// Python's str[:n]
    func prefixed(_ n: Int) -> String { String(prefix(max(0, n))) }
    /// Python's str[-n:]
    func suffixed(_ n: Int) -> String { String(suffix(max(0, n))) }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Python's text[:1].upper() + text[1:]
    var capitalisedFirst: String { isEmpty ? self : prefix(1).uppercased() + dropFirst() }
    /// ' '.join(w.capitalize() for w in name.split())
    var pretty: String {
        split(whereSeparator: { $0.isWhitespace }).map { w in w.prefix(1).uppercased() + w.dropFirst().lowercased() }
            .joined(separator: " ")
    }
    /// Python's str.title()
    var titled: String {
        var out = "", startOfWord = true
        for ch in self {
            if ch.isLetter {
                out += startOfWord ? ch.uppercased() : ch.lowercased()
                startOfWord = false
            } else {
                out.append(ch)
                startOfWord = true
            }
        }
        return out
    }
    var isDecimalNumber: Bool { !isEmpty && allSatisfy { $0.isASCII && $0.isNumber } }
}

func plural(_ n: Int, _ one: String = "", _ many: String = "s") -> String { n == 1 ? one : many }

func formatThousands(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.groupingSeparator = ","
    f.usesGroupingSeparator = true
    return f.string(from: NSNumber(value: n)) ?? String(n)
}

// MARK: - regular expressions (Python re, on ICU)

enum Re {
    private static var cache = [String: NSRegularExpression]()
    private static let lock = NSLock()

    static func rx(_ pattern: String, _ ignoreCase: Bool = false) -> NSRegularExpression {
        let key = (ignoreCase ? "i\u{1}" : "c\u{1}") + pattern
        lock.lock()
        defer { lock.unlock() }
        if let r = cache[key] { return r }
        let r = (try? NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : []))
            ?? (try! NSRegularExpression(pattern: "(?!x)x"))
        cache[key] = r
        return r
    }

    struct Match {
        let groups: [String?]
        let start: Int          // in UTF-16 units of the searched string
        let end: Int
        subscript(_ i: Int) -> String? { i < groups.count ? groups[i] : nil }
        var whole: String { groups.first.flatMap { $0 } ?? "" }
    }

    private static func make(_ m: NSTextCheckingResult, _ s: String) -> Match {
        var groups = [String?]()
        let ns = s as NSString
        for i in 0..<m.numberOfRanges {
            let r = m.range(at: i)
            groups.append(r.location == NSNotFound ? nil : ns.substring(with: r))
        }
        return Match(groups: groups, start: m.range.location, end: m.range.location + m.range.length)
    }

    static func search(_ p: String, _ s: String, i: Bool = false) -> Match? {
        let ns = s as NSString
        guard let m = rx(p, i).firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return make(m, s)
    }

    /// Anchored at the start, like re.match.
    static func match(_ p: String, _ s: String, i: Bool = false) -> Match? {
        let ns = s as NSString
        guard let m = rx(p, i).firstMatch(in: s, options: [.anchored], range: NSRange(location: 0, length: ns.length))
        else { return nil }
        return make(m, s)
    }

    static func fullmatch(_ p: String, _ s: String, i: Bool = false) -> Match? {
        search("^(?:" + p + ")\\z", s, i: i)
    }

    /// re.sub; the template uses $1 for groups.
    static func sub(_ p: String, _ template: String, _ s: String, i: Bool = false) -> String {
        let ns = s as NSString
        return rx(p, i).stringByReplacingMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length),
                                                withTemplate: template)
    }

    static func all(_ p: String, _ s: String, i: Bool = false) -> [Match] {
        let ns = s as NSString
        return rx(p, i).matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)).map { make($0, s) }
    }

    /// re.findall for a pattern with no groups.
    static func findall(_ p: String, _ s: String, i: Bool = false) -> [String] { all(p, s, i: i).map { $0.whole } }

    static func split(_ p: String, _ s: String) -> [String] {
        let ns = s as NSString
        var out = [String](), last = 0
        for m in rx(p).matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) {
            out.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            last = m.range.location + m.range.length
        }
        out.append(ns.substring(from: last))
        return out
    }
}

// MARK: - difflib

/// A port of Python's difflib.SequenceMatcher (no junk function).
struct SequenceMatcher {
    let a: [Character]
    let b: [Character]
    private var b2j = [Character: [Int]]()

    init(_ a: String, _ b: String) {
        self.a = Array(a)
        self.b = Array(b)
        for (j, ch) in self.b.enumerated() { b2j[ch, default: []].append(j) }
        let n = self.b.count
        if n >= 200 {                                   // autojunk: drop popular elements
            let ntest = n / 100 + 1
            for (k, v) in b2j where v.count > ntest { b2j[k] = nil }
        }
    }

    private func longest(_ alo: Int, _ ahi: Int, _ blo: Int, _ bhi: Int) -> (Int, Int, Int) {
        var besti = alo, bestj = blo, bestsize = 0
        var j2len = [Int: Int]()
        for i in alo..<ahi {
            var newj2len = [Int: Int]()
            for j in b2j[a[i]] ?? [] {
                if j < blo { continue }
                if j >= bhi { break }
                let k = (j2len[j - 1] ?? 0) + 1
                newj2len[j] = k
                if k > bestsize { besti = i - k + 1; bestj = j - k + 1; bestsize = k }
            }
            j2len = newj2len
        }
        while besti > alo && bestj > blo && a[besti - 1] == b[bestj - 1] {
            besti -= 1; bestj -= 1; bestsize += 1
        }
        while besti + bestsize < ahi && bestj + bestsize < bhi && a[besti + bestsize] == b[bestj + bestsize] {
            bestsize += 1
        }
        return (besti, bestj, bestsize)
    }

    func matchingBlocks() -> [(Int, Int, Int)] {
        var queue = [(0, a.count, 0, b.count)]
        var blocks = [(Int, Int, Int)]()
        while let q = queue.popLast() {
            let (alo, ahi, blo, bhi) = q
            let (i, j, k) = longest(alo, ahi, blo, bhi)
            if k > 0 {
                blocks.append((i, j, k))
                if alo < i && blo < j { queue.append((alo, i, blo, j)) }
                if i + k < ahi && j + k < bhi { queue.append((i + k, ahi, j + k, bhi)) }
            }
        }
        blocks.sort { ($0.0, $0.1) < ($1.0, $1.1) }
        var merged = [(Int, Int, Int)]()
        var i1 = 0, j1 = 0, k1 = 0
        for (i2, j2, k2) in blocks {
            if i1 + k1 == i2 && j1 + k1 == j2 {
                k1 += k2
            } else {
                if k1 > 0 { merged.append((i1, j1, k1)) }
                i1 = i2; j1 = j2; k1 = k2
            }
        }
        if k1 > 0 { merged.append((i1, j1, k1)) }
        merged.append((a.count, b.count, 0))
        return merged
    }

    func ratio() -> Double {
        let total = a.count + b.count
        if total == 0 { return 1.0 }
        let matches = matchingBlocks().reduce(0) { $0 + $1.2 }
        return 2.0 * Double(matches) / Double(total)
    }

    func quickRatio() -> Double {
        var avail = [Character: Int]()
        for ch in b { avail[ch, default: 0] += 1 }
        var matches = 0
        for ch in a {
            if let n = avail[ch], n > 0 { avail[ch] = n - 1; matches += 1 }
        }
        let total = a.count + b.count
        return total == 0 ? 1.0 : 2.0 * Double(matches) / Double(total)
    }

    func realQuickRatio() -> Double {
        let total = a.count + b.count
        return total == 0 ? 1.0 : 2.0 * Double(min(a.count, b.count)) / Double(total)
    }
}

/// difflib.get_close_matches
func closeMatches(_ word: String, _ possibilities: [String], n: Int = 3, cutoff: Double = 0.6) -> [String] {
    var scored = [(Double, String)]()
    for x in possibilities {
        let s = SequenceMatcher(x, word)
        if s.realQuickRatio() >= cutoff && s.quickRatio() >= cutoff {
            let r = s.ratio()
            if r >= cutoff { scored.append((r, x)) }
        }
    }
    scored.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 > $1.1 }
    return scored.prefix(n).map { $0.1 }
}

// MARK: - JSON helpers

enum JSONKind: String { case bool, number, string, dict, list, null, other }

func jsonKind(_ v: Any?) -> JSONKind {
    guard let v = v else { return .null }
    if v is NSNull { return .null }
    if let n = v as? NSNumber {
        return CFGetTypeID(n) == CFBooleanGetTypeID() ? .bool : .number
    }
    if v is String { return .string }
    if v is [String: Any] { return .dict }
    if v is [Any] { return .list }
    return .other
}

func jsonString(_ obj: Any, pretty: Bool = false) -> String {
    guard JSONSerialization.isValidJSONObject(obj),
          let d = try? JSONSerialization.data(withJSONObject: obj, options: pretty ? [.prettyPrinted, .sortedKeys] : [])
    else { return "{}" }
    return String(decoding: d, as: UTF8.self)
}

/// The first JSON value at the start of `text` (Python's JSONDecoder.raw_decode, for objects).
func rawDecodeObject(_ text: Substring) -> [String: Any]? {
    guard let start = text.firstIndex(where: { !$0.isWhitespace }), text[start] == "{" else { return nil }
    var depth = 0, inString = false, escaped = false
    var i = start
    while i < text.endIndex {
        let ch = text[i]
        if inString {
            if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
        } else if ch == "\"" {
            inString = true
        } else if ch == "{" {
            depth += 1
        } else if ch == "}" {
            depth -= 1
            if depth == 0 {
                let piece = text[start...i]
                guard let d = piece.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
                return obj
            }
        }
        i = text.index(after: i)
    }
    return nil
}

extension Dictionary where Key == String, Value == Any {
    func bool(_ k: String) -> Bool { (self[k] as? NSNumber)?.boolValue ?? false }
    func string(_ k: String, _ def: String = "") -> String { self[k] as? String ?? def }
    func int(_ k: String, _ def: Int = 0) -> Int { (self[k] as? NSNumber)?.intValue ?? def }
    func double(_ k: String, _ def: Double = 0) -> Double { (self[k] as? NSNumber)?.doubleValue ?? def }
    func dict(_ k: String) -> [String: Any]? { self[k] as? [String: Any] }
    func list(_ k: String) -> [Any]? { self[k] as? [Any] }
    func strings(_ k: String) -> [String]? { (self[k] as? [Any])?.compactMap { $0 as? String } }
}

// MARK: - numbers

func median(_ v: [Int]) -> Double {
    if v.isEmpty { return 0 }
    let s = v.sorted()
    let n = s.count
    return n % 2 == 1 ? Double(s[n / 2]) : Double(s[n / 2 - 1] + s[n / 2]) / 2
}

func median(_ v: [Double]) -> Double {
    if v.isEmpty { return 0 }
    let s = v.sorted()
    let n = s.count
    return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
}

/// numpy.percentile with linear interpolation.
func percentile(_ v: [Double], _ q: Double) -> Double {
    if v.isEmpty { return 0 }
    let s = v.sorted()
    let pos = (Double(s.count) - 1) * q / 100
    let lo = Int(pos.rounded(.down)), hi = min(s.count - 1, lo + 1)
    return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
}

/// Python's round() to an Int (banker's rounding, as Python 3 does).
@inline(__always) func pyRound(_ x: Double) -> Int { Int(x.rounded(.toNearestOrEven)) }

/// Python's int() on a float: toward zero.
@inline(__always) func pyInt(_ x: Double) -> Int { Int(x.rounded(.towardZero)) }

/// Python's floor division for Ints.
@inline(__always) func floorDiv(_ a: Int, _ b: Int) -> Int {
    let q = a / b
    return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q
}

/// Split sorted indices wherever they jump by more than gap (game.runs).
func runs(_ idx: [Int], _ gap: Int) -> [(Int, Int)] {
    guard let first = idx.first else { return [] }
    var out = [(Int, Int)](), start = first, prev = first
    for v in idx.dropFirst() {
        if v - prev > gap { out.append((start, prev)); start = v }
        prev = v
    }
    out.append((start, prev))
    return out
}

// MARK: - screen-read text

/// Matching for text read off the screen, where the font's look-alikes swap (game.py's exact/fold/fuzzy_*).
enum Fuzzy {
    /// Search text that finds only `name`: ^ and $ pin both ends, symbols typed as themselves ([ ] as any).
    static func exact(_ name: String) -> String {
        var s = ""
        for ch in name.lowercased() {
            if "()%.+*?^$-".contains(ch) { s += "%" + String(ch) }
            else if ch == "[" || ch == "]" { s += "." }
            else { s.append(ch) }
        }
        return "^" + s + "$"
    }

    /// Lower case, no spaces or marks, a/q/0 as o, l/1/|/! as i, 5 as s, rn as m, vv as w.
    static func fold(_ text: String?) -> String {
        var s = (text ?? "").lowercased().replacingOccurrences(of: "rn", with: "m").replacingOccurrences(of: "vv", with: "w")
        let swap: [Character: Character] = ["a": "o", "q": "o", "0": "o", "l": "i", "1": "i", "|": "i", "!": "i", "5": "s"]
        s = String(s.map { swap[$0] ?? $0 })
        return String(s.filter { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") })
    }

    /// Does `word` show in screen-read `text`: exactly once folded, or (5+ letters) as a close stretch of it.
    static func has(_ text: String?, _ word: String, cutoff: Double = 0.8) -> Bool {
        let t = Array(fold(text)), w = fold(word)
        if w.isEmpty { return false }
        if String(t).contains(w) { return true }
        if w.count < 5 { return false }                  // one letter off a short word is another word
        for n in [w.count - 1, w.count, w.count + 1] {
            for i in 0..<max(1, t.count - n + 1) {
                let piece = String(t[min(i, t.count)..<min(t.count, i + n)])
                if SequenceMatcher(piece, w).ratio() >= cutoff { return true }
            }
        }
        return false
    }

    /// Two screen reads of the same words?
    static func same(_ a: String?, _ b: String?, cutoff: Double = 0.8) -> Bool {
        let x = fold(a), y = fold(b)
        return !x.isEmpty && SequenceMatcher(x, y).ratio() >= cutoff
    }

    /// Does the search box show `term`? A cut-off read ("strong" for strange controller) counts too.
    static func landed(_ read: String?, _ term: String) -> Bool {
        guard let r = read else { return false }
        return has(r, term) || (fold(r).count >= 5 && has(term, r))
    }

    /// Is a screen-read item name `term`, whole? One odd letter may pass (8+ letters); a longer or shorter
    /// name (II for I) never does.
    static func nameIs(_ read: String, _ term: String) -> Bool {
        let a = Array(fold(read)), b = Array(fold(term))
        if b.isEmpty || a.count != b.count { return false }
        return zip(a, b).filter { $0 != $1 }.count <= (b.count >= 8 ? 1 : 0)
    }
}
