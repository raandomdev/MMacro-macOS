import Foundation

/// Keep one aura equipped through Aura Storage (equip.py).
/// The Equip/Unequip button wins over the log, which can keep naming the old aura.
enum Equip {
    static let TRIES = 3
    static let EQUIP_WAIT_S = 10.0           // wait for Unequip (or the log) after Equip; never press twice
    static let CELLS = (1...8).map { "auraStorageAuraCell[1,\($0)]" } + (1...8).map { "auraStorageAuraCell[2,\($0)]" }
    static let REGULAR = "auraStorageAuraRegularTab"
    static let NAME_AREA = ["auraStorageAuraSelectedPreview", "auraStorageAuraInfoPanel"]

    static func norm(_ s: String?) -> String { Auras.norm(s) }

    /// The aura `text` means: exact, the only one containing it, else the closest. nil if nothing's close.
    static func resolve(_ text: String) -> String? {
        let want = norm(text)
        if want.isEmpty { return nil }
        let names = Auras.names()
        if let exact = names.first(where: { norm($0) == want }) { return exact }
        let inside = names.filter { norm($0).contains(want) }
        if inside.count == 1 && want.count >= 3 { return inside[0] }
        let close = closeMatches(want, names.map { norm($0) }, n: 1, cutoff: 0.8)
        guard let c = close.first else { return nil }
        return names.first { norm($0) == c }
    }

    /// What to type in search: the name without symbols if that still matches, else its longest word.
    /// Exact search with symbols dropped, then the loose one.
    /// Exact search (symbols the labels don't show left out), then the loose one for labels with extra letters.
    static func searchTerms(_ name: String) -> [String] {
        let raw = name.components(separatedBy: "_")
        let parts = raw.map { Re.sub("\\s+", " ", Re.sub("[^\\x20-\\x7e]+", " ", $0)).trimmed }
        // a part of only symbols: no " : " or anchor on that end, the label still has it
        var plain = parts.filter { !$0.isEmpty }.joined(separator: " : ")
        if plain.isEmpty { plain = name }
        let inner = raw.filter { !Re.sub("[^\\x20-\\x7e]+", "", $0).trimmed.isEmpty }.map { p -> String in
            let edge = CharacterSet(charactersIn: " ").union(CharacterSet(p.unicodeScalars.filter { $0.value < 0x20 || $0.value > 0x7e }))
            return Re.sub("(?<=[\\x21-\\x7e])\\s*[^\\x20-\\x7e]+\\s*(?=[\\x21-\\x7e])", "\u{1}", p.trimmingCharacters(in: edge))
        }.joined(separator: " : ")
        var term = Fuzzy.exact(inner.isEmpty ? plain : inner).replacingOccurrences(of: "\u{1}", with: ".*")   // a symbol inside: anything
        if parts.contains(where: { !$0.isEmpty }) {
            if parts.first?.isEmpty == true { term.removeFirst() }
            if parts.last?.isEmpty == true { term.removeLast() }
        }
        let loose = searchTerm(parts.first!.isEmpty || parts.last!.isEmpty ? plain : name)
        return [term, loose].reduce(into: [String]()) { if !$1.isEmpty && !$0.contains($1) { $0.append($1) } }
    }

    /// The name without symbols if that still matches, else its longest word.
    static func searchTerm(_ name0: String) -> String {
        let name = name0.replacingOccurrences(of: "_", with: " : ")
        for keep in ["[^\\x20-\\x7e]+", "[^A-Za-z0-9 ]+"] {
            let plain = Re.sub("\\s+", " ", Re.sub(keep, " ", name)).trimmed
            if plain.count >= 3 && name.lowercased().contains(plain.lowercased()) {
                return Re.sub("[\\^$()%.\\[\\]*+?-]", ".", plain)
            }
        }
        let words = Re.findall("[A-Za-z0-9]+", name)
        return words.max { $0.count < $1.count } ?? ""
    }

    struct Row { let text: String; let top: Double; let bottom: Double }

    /// OCR lines as (text, top, bottom), in rgb's pixels, upscaled 3x when small.
    static func readRows(_ rgb: RGBImage?, small: Int = 40) -> [Row] {
        guard let rgb = rgb, !rgb.isEmpty else { return [] }
        let k = rgb.height < small ? 3.0 : 1.0
        let img = k > 1 ? rgb.resized(rgb.width * 3, rgb.height * 3) : rgb
        return OCR.read(img).map { Row(text: $0.text, top: $0.top / k, bottom: $0.bottom / k) }
    }

    static func read(_ rgb: RGBImage?, small: Int = 40) -> [String] { readRows(rgb, small: small).map { $0.text } }

    /// "equip", "unequip" or nil if unsure. Never press on nil: on a worn aura it takes it off.
    static func button() -> String? {
        guard let rgb = Points.grab("auraStorageAuraEquipButton"), !rgb.isEmpty else { return nil }
        let ink = lettering(rgb)
        if let seen = Labels.equipButton(rgb), ink == seen || ink == nil { return seen }   // by its look first
        let words = norm(read(rgb).joined(separator: " "))
        if words.contains("nequip") || words.contains("unequ") { return "unequip" }
        if Re.fullmatch("equip", words) != nil { return ink == "unequip" ? nil : "equip" }  // a red "Equip" is a misread
        return ink
    }

    /// Green text "equip", red "unequip", else nil.
    static func lettering(_ rgb: RGBImage) -> String? {
        let lit = (0..<rgb.count).map { i in Int(max(rgb.px[i * 3], rgb.px[i * 3 + 1], rgb.px[i * 3 + 2])) }
        let cut = median(lit) + 40
        var n = 0, r = 0.0, g = 0.0, b = 0.0
        for i in 0..<rgb.count where Double(lit[i]) > cut {     // text is much brighter than the fill
            n += 1
            r += Double(rgb.px[i * 3]); g += Double(rgb.px[i * 3 + 1]); b += Double(rgb.px[i * 3 + 2])
        }
        if Double(n) < 0.02 * Double(rgb.count) || n == 0 { return nil }
        r /= Double(n); g /= Double(n); b /= Double(n)
        if g > r + 40 { return "equip" }
        if r > g + 40 && r > b + 20 { return "unequip" }
        return nil
    }

    /// norm with o and a merged: OCR reads a as o.
    static func fold(_ text: String) -> String { norm(text).replacingOccurrences(of: "o", with: "a") }

    /// N from a "1 in N" line, else nil.
    static func oddsOf(_ line: String) -> Int? {
        let s = Re.sub("\\s", "", line.lowercased())
        guard let m = Re.fullmatch("[1il|t]?(?:[il1|]n|m)([0-9o][0-9o,.]*)", s), let g = m[1] else { return nil }
        return Int(Re.sub("[^0-9]", "", g.replacingOccurrences(of: "o", with: "0")).prefix(18))
    }

    /// `name`, unless it may be the start of a longer name whose 2nd line OCR lost.
    static func oddsCheck(_ name: String, _ lines: [String], _ high: Bool = false) -> String? {
        let table = Auras.table()
        let n = norm(name)
        let longer = table.keys.filter { $0 != n && $0.hasPrefix(n) }
        if longer.isEmpty { return name }
        guard let odds = lines.lazy.compactMap({ oddsOf($0) }).first else { return high ? nil : name }
        if odds == table[n]?.0 { return name }
        let match = longer.filter { table[$0]?.0 == odds }
        if match.count == 1 { return Auras.names().first { norm($0) == match[0] } }
        return match.isEmpty ? name : nil              // an odd number that fits no longer name is a misread
    }

    /// The aura the left panel names, or nil.
    static func shown() -> String? {
        let boxes = NAME_AREA.compactMap { Points.box($0) }
        if boxes.count != NAME_AREA.count { return nil }
        let area = IBox(boxes.map { $0.l }.min()!, boxes.map { $0.t }.min()!, boxes.map { $0.r }.max()!,
                        boxes.map { $0.b }.max()!)
        let all = readRows(Screen.grab(area), small: 200)
        let lines = all.map { $0.text }
        var keys = [String: String]()
        for n in Auras.names() where !fold(n).isEmpty { keys[fold(n)] = n }
        let p = boxes[0]
        let mid = Double(p.t - area.t) + 0.4 * Double(p.h)          // where a one-line name is centred
        // only the name line: "STARSCOURGE" + "[Information]" must not pass as STARSCOURGE : RADIANT
        let rows = all.filter { ($0.top + $0.bottom) / 2 < Double(p.b - area.t) && oddsOf($0.text) == nil }
        // long names wrap, so try line pairs first, near misses too
        var pairs = [(String, Double, Double, Double)]()
        for (i, a) in rows.enumerated() {
            for b in rows[(i + 1)...] { pairs.append((a.text + b.text, a.top, b.bottom, 2)) }
        }
        let singles = rows.map { ($0.text, $0.top, $0.bottom, 1.0) }
        for group in [pairs, singles] {
            let tries = group.compactMap { item -> (String, Bool)? in
                let (t, top, bot, n) = item
                let f = fold(t)
                return f.isEmpty ? nil : (f, mid - (top + bot) / 2 > 0.25 * (bot - top) / n)
            }
            for (line, high) in tries { if let k = keys[line] { return oddsCheck(k, lines, high) } }
            for (line, high) in tries {
                if let c = closeMatches(line, Array(keys.keys), n: 1, cutoff: 0.8).first, let k = keys[c] {
                    return oddsCheck(k, lines, high)
                }
            }
        }
        for r in rows {                              // world text behind the panel can join in
            let inside = keys.keys.filter { $0.count >= 4 && fold(r.text).contains($0) }
            if let longest = inside.max(by: { $0.count < $1.count }), let k = keys[longest] {
                return oddsCheck(k, lines, true)     // the rest may be a misread longer name: odds decide
            }
        }
        return nil
    }

    static func nap(_ seconds: Double, _ halt: () -> Bool) -> Bool {
        let end = mono() + seconds * Game.LIMIT
        while mono() < end {
            if halt() { return false }
            rest(0.02)
        }
        return !halt()
    }

    /// Search the open Aura Storage and click cells (minus `skip`) until the panel names `aura`.
    static func find(_ aura: String, _ halt: () -> Bool, _ tell: (String) -> Void, _ skip: Set<String> = []) -> String? {
        if halt() || !Points.click(REGULAR, 0.2) { return nil }
        let word = Re.findall("[A-Za-z0-9]{3,}", aura).max { $0.count < $1.count } ?? ""     // last try: its label may lack the symbols
        var terms = searchTerms(aura)
        if !word.isEmpty && !terms.contains(word) { terms.append(word) }
        for term in terms {                                // exact first, then loose
            if !Points.click("auraStorageAuraSearchContent", 0.15) { return nil }
            Input.typeTerm(term)
            if !nap(0.5, halt) { return nil }
            var last = ""
            for cell in CELLS where !skip.contains(cell) {     // copies and variants share a name
                if halt() || !Points.click(cell, 0.2) { return nil }
                let now = shown()
                if let n = now, norm(n) == norm(aura) { return cell }
                // nothing new named = past the last result; each read takes a while on a slow PC
                guard let n = now, norm(n) != last else { break }
                last = norm(n)
            }
        }
        return nil
    }

    /// Close Aura Storage, or click its X anyway.
    static func shut() {
        if !Game.closeInventory() {
            Points.click("auraStorageAuraCloseButton", 0.2)
            Game.parkPointer()
        }
    }

    /// Equip `aura` through Aura Storage. True once it's on.
    static func equip(_ aura: String, _ halt: () -> Bool, _ tell: (String) -> Void = { say($0) },
                      logged: (Double) -> Bool = { _ in false }, other: (Double) -> String? = { _ in nil }) -> Bool {
        if Roblox.takeForeground() == nil { return false }
        var wrong = Set<String>()                    // cells that turned out to be another aura
        for go in 1...TRIES {
            if halt() { return false }
            if !Game.openByClick("aura_storage", halt) {
                if halt() { return false }
                shut()                               // the side button toggles, so it may be open anyway
                tell("Aura Storage did not open (go \(go) of \(TRIES))")
                continue
            }
            guard let cell = find(aura, halt, tell, wrong) else {
                shut()
                if halt() { return false }
                tell("\(aura) not found in Aura Storage (go \(go) of \(TRIES))")
                continue
            }
            var state = button()
            for _ in 0..<2 {                                 // right after joining the button can draw late
                if state != nil || !nap(1.0, halt) { break }
                state = button()
            }
            if let now = shown(), norm(now) != norm(aura) {      // a cell click can land late
                wrong.insert(cell)
                shut()
                tell("\(cell) turned out to be \(now) (a cell click landed late) (go \(go) of \(TRIES))")
                continue
            }
            if state == "unequip" {
                tell("\(aura) is equipped (its button says Unequip)")
                shut()
                return true
            }
            if state == nil && Game.shutDaily() {                 // Daily Rewards can pop over it after joining
                tell("WARN left_open_closed what=\"Daily Rewards\"")
                state = button()
            }
            if state == nil {
                let on = logged(0)
                tell("\(aura): the Equip button could not be read, so it is not pressed (Roblox's log says it is "
                     + "\(on ? "equipped" : "not equipped"); an odd window shape does this: leave fullscreen for a "
                     + "window MMacro sizes)")
                shut()
                return on
            }
            let since = wall()
            if !Points.click("auraStorageAuraEquipButton", 0.1) {
                shut()
                return false
            }
            let end = mono() + EQUIP_WAIT_S * Game.LIMIT
            var how: String?
            while mono() < end && !halt() {
                if button() == "unequip" {
                    how = "the button now says Unequip"
                } else if logged(since) {
                    how = "Roblox's log says so"
                }
                if how != nil { break }
                rest(0.2)
            }
            if how != nil && nap(1.0, halt), let o = other(since) {
                tell("Roblox's log says \(o) went on instead (a cell read wrong): trying the next one (go \(go) of \(TRIES))")
                wrong.insert(cell)
                shut()
                continue
            }
            let now = how != nil ? shown() : nil     // clicks land in order, so the panel names what really went on
            if let n = now, norm(n) != norm(aura) {
                tell("\(n) went on instead (a cell click landed late): trying the next one (go \(go) of \(TRIES))")
                wrong.insert(cell)
                shut()
                continue
            }
            if let h = how {
                tell("\(aura) equipped (\(h))")
                shut()
                return true
            }
            if halt() { return false }
            // never press again: the same button takes it off
            tell("\(aura) not equipped yet: its press may still land, so it is checked again later")
            shut()
            return false
        }
        if !halt() { tell("\(aura) could not be equipped after \(TRIES) goes") }
        return false
    }

    /// Take `aura` off through Aura Storage (its button reads Unequip while worn); true once it is off.
    static func unequip(_ aura: String, _ halt: () -> Bool, _ tell: (String) -> Void = { say($0) }) -> Bool {
        if Roblox.takeForeground() == nil || !Game.openByClick("aura_storage", halt) { return false }
        let state = find(aura, halt, tell) != nil ? button() : nil
        if state != "unequip" {
            shut()
            return state == "equip"                  // found and not worn: already off
        }
        let ok = Points.click("auraStorageAuraEquipButton", 0.1)
        let end = mono() + EQUIP_WAIT_S * Game.LIMIT
        while ok && mono() < end && !halt() && button() != "equip" { rest(0.2) }
        let off = button() == "equip"
        tell("unequip_\(off ? "done" : "unsure") aura=\"\(aura)\"")
        shut()
        return off
    }
}
