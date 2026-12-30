import Foundation

/// Auto pop: use picked potions from the Inventory as soon as a picked biome starts (potions.py).
/// The Use box is set to 1 and Use pressed once per potion, each one seen to take.
/// Names' colours are checked so a brother potion isn't used.
enum Potions {
    static let POTIONS = ["Heavenly Potion", "Oblivion Potion", "Godlike Potion", "Transcendent Potion", "Godly Potion",
                          "Potion of Bound", "Warp Potion", "Jewelry Potion", "Zombie Potion", "Rage Potion", "Diver Potion",
                          "Fortune Potion I", "Fortune Potion II", "Fortune Potion III", "Haste Potion I", "Haste Potion II",
                          "Haste Potion III", "Lucky Potion", "Speed Potion", "Red Moon Potion I", "Red Moon Potion II",
                          "Potion of the Dune", "Pump King's Blood", "Tear of the Goddess", "Tidal Shifter Potion"]
    /// An Auto Potions entry that walks the obby instead of using a potion: 1 = on, 0 = off.
    static let BLESSING = "Obby blessing"
    static let POP = POTIONS + [BLESSING]
    static let BLESS_WARN = "Not recommended. Each walk takes 1 to 3 minutes and affects your fishing and every other feature in use."
    static let TIERS: [String: (Double, Double, Double)] = [
        "Fortune Potion I": (105, 255, 122), "Fortune Potion II": (52, 142, 64), "Fortune Potion III": (44, 101, 29),
        "Haste Potion I": (128, 187, 219), "Haste Potion II": (4, 175, 236), "Haste Potion III": (9, 137, 207),
    ]
    static let GAP_S = 0.15
    static let MAX_USES = 300

    /// The search for `name` (searchItem pins both ends, so a shorter name never lists the longer ones).
    static func term(_ name: String) -> String { name.lowercased() }

    private static func family(_ name: String) -> String {
        guard let r = name.range(of: " ", options: .backwards) else { return name }
        return String(name[..<r.lowerBound])
    }

    /// nil if the result's name colour fits `name`, else the brother potion it looks like (or "unreadable").
    static func looksLike(_ slot: Int, _ name: String) -> String? {
        if TIERS[name] == nil { return nil }
        guard let rgb = Game.nameRGB(slot) else { return "unreadable" }
        let kin = TIERS.keys.filter { family($0) == family(name) }
        let best = kin.min { a, b in
            let ta = TIERS[a]!, tb = TIERS[b]!
            let da = pow(rgb.0 - ta.0, 2) + pow(rgb.1 - ta.1, 2) + pow(rgb.2 - ta.2, 2)
            let db = pow(rgb.0 - tb.0, 2) + pow(rgb.1 - tb.1, 2) + pow(rgb.2 - tb.2, 2)
            return da < db
        }
        return best == name ? nil : best
    }

    /// Use up to `want` of potion `name` in as few Uses as the game takes; returns how many were used.
    static func use(_ name: String, _ want: Int, _ halt: () -> Bool, _ tell: (String) -> Void) -> Int {
        if Roblox.takeForeground() == nil || !Game.openByClick("inventory", halt) {
            tell("ERROR inventory_open_failed potion=\"\(name)\"")
            return 0
        }
        if halt() || !Game.pressPoint("items", settle: 0.3) { return 0 }
        var slot: Int?
        for _ in 0..<3 {
            slot = Game.searchItem(term(name), tell, halt, { Game.paced($0); return true })
            guard let s = slot, let other = looksLike(s, name) else { break }
            tell("WARN potion_tier_mismatch potion=\"\(name)\" seen=\"\(other)\"")
            slot = nil
        }
        guard let s = slot else {
            if !halt() { tell("potion_not_found potion=\"\(name)\"") }
            return 0
        }
        guard Game.searched == term(name) else { return 0 }        // only spends what was searched
        let n = max(0, min(want, MAX_USES))
        var used = 0, chunk = n, ours = false
        while used < n && chunk > 0 && !halt() {                   // all at once; a refused amount is halved
            chunk = min(chunk, n - used)
            if Game.useSlot(s, tell, 0.3, halt, ours: ours, n: chunk) {
                used += chunk
                Game.paced(GAP_S)
            } else if chunk > 1 && !halt() && Game.useLit() {      // refused, still picked
                chunk /= 2
            } else {
                break                                               // none left, or Use won't take
            }
            ours = true
        }
        tell("potion_used potion=\"\(name)\" n=\(used) asked=\(n)")
        return used
    }
}
