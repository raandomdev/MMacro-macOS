import Foundation

/// Fixes screen reads: look-alike words ("Roiny" -> "Rainy"), two words run together, and long words missing their
/// last letter ("ENTROP"). Short words, plurals, and words with digits or symbols stay as read (autocorrect.py).
enum Autocorrect {
    static let UI = ["Purchase", "Confirm", "Sell", "All", "Claim", "Rewards", "Accept", "Dismiss", "Offer", "required", "Inventory",
                     "Quests", "Quest", "Collection", "Exit", "Open", "Shop", "Buy", "Amount", "Search", "Equip", "Unequip", "Close",
                     "Auto", "Craft", "Cauldron", "Biome", "Selector", "Fishing", "Catch", "Daily", "Skip", "Click", "Leave",
                     "Teleport", "Merchant", "Lucky", "Points", "Aura", "Storage", "Items", "Potions", "Hour", "Glass", "Essence",
                     "Bottle", "Eternal", "Feather", "Grail", "Resonance", "Breakthrough", "Delivery", "Player", "Hunt", "Meditation",
                     "Fisher", "Angler", "Hunter", "Legendary", "Uncommon", "Common", "Rare", "Epic", "Mythic", "Exotic", "Divine"]
    static let LONG = 6                  // cut-off fixes only for reads this long
    static let SHORT = 5                 // look-alike swaps only for words this long (Roman numerals aside)

    private static let lock = NSLock()
    private static var vocabCache: [String: String?]?       // fold -> word, nil for a fold two words share
    private static var cache = [String: String]()            // words already put right (bounded)

    /// Every name MMacro knows, as single words.
    private static func words() -> [String] {
        var names = UI + Merchant.KNOWN_ITEMS + Potions.POTIONS + Crafter.CRAFTABLE + QuestBoard.NAME_WORDS
        names += Stats.MERCHANTS + Stats.ITEMS + QuestBoard.NPCS.map { $0.1 }
        names += Selector.ORDER.map { $0.0 } + Selector.ORDER.map { $0.1 }
        names += Chalice.ORDER + Chalice.ORDER.compactMap { Chalice.BOOST[$0]?.0 }
        names += Auras.names() + Discord.BIOME_COLOURS.map { $0.0 }
        return names.flatMap { n in
            n.components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
                .filter { $0.count >= 2 && $0.allSatisfy { $0.isASCII } }
        }
    }

    /// Built once per run; an aura added by the live list mid-run waits for the next start.
    static func vocab() -> [String: String?] {
        lock.lock()
        defer { lock.unlock() }
        if let v = vocabCache { return v }
        var out = [String: String?]()
        for w in words() {
            let f = Fuzzy.fold(w)
            if f.isEmpty { continue }
            if let had = out[f] {
                guard let old = had, old.lowercased() == w.lowercased() else { out[f] = .some(nil); continue }
                out[f] = .some(isUpper(w) ? old : w)          // same word in two cases: the one not in capitals
            } else {
                out[f] = .some(w)
            }
        }
        vocabCache = out
        return out
    }

    private static func isUpper(_ s: String) -> Bool { s == s.uppercased() && s != s.lowercased() }
    private static func isLower(_ s: String) -> Bool { s == s.lowercased() && s != s.uppercased() }

    /// The known word in the read word's case: SELL stays shouty, sell stays small.
    private static func style(_ read: String, _ word: String) -> String {
        if isUpper(read) && read.count > 1 { return word.uppercased() }
        if isLower(read) { return word.lowercased() }
        if read.first?.isUppercase == true && (isLower(word) || (isUpper(word) && word.count > 3)) {
            return isUpper(word) ? word.prefix(1).uppercased() + word.dropFirst().lowercased()
                : word.prefix(1).uppercased() + word.dropFirst()
        }
        return word
    }

    /// One read word put right, or as read.
    static func word(_ w: String) -> String {
        lock.lock()
        if let hit = cache[w] { lock.unlock(); return hit }
        lock.unlock()
        let out = fixWord(w)
        lock.lock()
        if cache.count > 4096 { cache.removeAll(keepingCapacity: true) }   // bounded, like the Python lru_cache
        cache[w] = out
        lock.unlock()
        return out
    }

    private static func fixWord(_ w: String) -> String {
        let core = w.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?:;\"()[]"))
        if core.count < 2 || Re.search("^[A-Za-z']+$", core) == nil { return w }     // digits, Shift+S, -ON: as read
        let v = vocab(), f = Fuzzy.fold(core)
        var fix: String? = v[f] ?? nil
        if let x = fix, f.count < SHORT, Re.search("^[IVX]+$", x) == nil { fix = nil }   // an/on, Last/Lost: too short
        let chars = Array(f)
        if fix == nil && chars.count >= 6 {               // two known words run together
            for i in 3..<(chars.count - 2) {
                if let a = v[String(chars[..<i])] ?? nil, let b = v[String(chars[i...])] ?? nil {
                    fix = a + " " + b
                    break
                }
            }
        }
        if fix == nil && chars.count >= LONG {            // last letter cut off: ENTROP, cauldro
            let ends = Set(v.compactMap { k, word -> String? in
                guard let wd = word, k.count == chars.count + 1, k.hasPrefix(f) else { return nil }
                return wd
            })
            fix = ends.count == 1 ? ends.first : nil
        }
        guard let x = fix, x.lowercased() != core.lowercased(), let r = w.range(of: core) else { return w }
        return w.replacingCharacters(in: r, with: style(core, x))
    }

    /// A read line with every word put right.
    static func fix(_ text: String) -> String {
        if text.isEmpty { return text }
        return text.components(separatedBy: " ").map(word).joined(separator: " ")
    }
}
