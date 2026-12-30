import Foundation

/// Fischl's daily shop: open it, look at every card the player can buy, buy all but the skipped ones (fischl.py).
enum Fischl {
    static let ITEMS = ["Lucky Potion", "Lucky Potion L", "Lucky Potion XL", "Fortune Potion I", "Fortune Potion II",
                        "Fortune Potion III", "Speed Potion", "Speed Potion L", "Speed Potion XL", "Haste Potion I",
                        "Haste Potion II", "Haste Potion III", "Mixed Potion", "Rage Potion", "Diver Potion", "Jewelry Potion",
                        "Zombie Potion", "Godly Potion (Zeus)", "Godly Potion (Hades)", "Godly Potion (Poseidon)",
                        "Potion of Bound", "Heavenly Potion", "Godlike Potion", "Oblivion Potion", "Strange Potion I",
                        "Strange Potion II", "Warp Potion", "Stella's Candle", "Portable Device", "Rune of Eclipse"]
    static let REVEAL_S = 1.5            // a hidden card flips open
    static let BUY_S = 2.0               // the shop answers a buy
    static let READS = 3                 // tries at a card's name

    /// The card's empty left edge: a hidden card flips open there, an open one ignores it.
    static func cardSpot(_ i: Int) -> (Int, Int)? {
        Points.box("dailyShopCard[\(i)]").map { (pyRound(Double($0.l) + 0.06 * Double($0.w)), pyRound(Double($0.t) + 0.45 * Double($0.h))) }
    }

    /// The card's name as read, without its '[x15]' count.
    static func readCard(_ i: Int) -> String {
        guard let img = Points.grab("dailyShopCardName[\(i)]"), !img.isEmpty else { return "" }
        return Re.sub("\\s*\\[.*$", "", Merchant.readLines(img.scaled(2).padded(16)).joined(separator: " ")).trimmed
    }

    /// The entry of `names` the card shows, or nil; look-alikes ('Lucky Potion L' for 'Lucky Potion') don't count.
    static func listed(_ seen: String, _ names: [String]) -> String? {
        if seen.isEmpty || names.isEmpty { return nil }
        let item = Merchant.identify(seen, names + (ITEMS + Merchant.KNOWN_ITEMS).filter { !names.contains($0) })
        return item.flatMap { names.contains($0) ? $0 : nil }
    }

    private static func close(_ a: String, _ b: String) -> Bool {
        let squash = { (s: String) in Merchant.clean(s).replacingOccurrences(of: " ", with: "") }
        return SequenceMatcher(squash(a), squash(b)).ratio() >= 0.8
    }

    /// The shop items the whole read could be: one, all of I/II/III when the numeral was lost, or none when the read
    /// is unclear or carries more than one name.
    static func couldBe(_ seen: String) -> [String] {
        if let item = listed(seen, ITEMS + Merchant.KNOWN_ITEMS) {
            return ITEMS.contains(item) && close(seen, item) ? [item] : []       // not sold here: a misread
        }
        let base = Re.sub("[\\s!|1Il]+$", "", seen)
        return ITEMS.filter { Re.search(" I+$", $0) != nil && close(base, Re.sub(" I+$", "", $0)) }
    }

    /// How much the card's name looks like each of `names` in the game's own font (0 to 1).
    static func looks(_ i: Int, _ names: [String]) -> [String: Double] {
        guard let img = Points.grab("dailyShopCardName[\(i)]"), !img.isEmpty else {
            return Dictionary(uniqueKeysWithValues: Set(names).map { ($0, 0.0) })
        }
        let w = 0.95 * Double(img.width), h = 0.7 * Double(img.height)          // the name fills most of its strip
        return Dictionary(uniqueKeysWithValues: Set(names).map { n in
            (n, Labels.find(img, n, Labels.sizes(n, w, h), plane: Labels.bright).0)
        })
    }

    /// The skipped item the card looks more like than what was read, or nil. Look-alikes ('Lucky Potion' and
    /// 'Lucky Potion L') are left to the read: one is inside the other, so their looks tie.
    static func skipped(_ i: Int, _ maybe: [String], _ skip: [String]) -> String? {
        let rivals = skip.filter { n in ITEMS.contains(n) && !maybe.contains { $0.hasPrefix(n) || n.hasPrefix($0) } }
        if rivals.isEmpty { return nil }
        let v = looks(i, maybe + rivals)
        guard let top = rivals.max(by: { (v[$0] ?? 0) < (v[$1] ?? 0) }) else { return nil }
        return (v[top] ?? 0) >= (maybe.map { v[$0] ?? 0 }.max() ?? 0) ? top : nil
    }

    /// Seconds until the shop changes, from its HH:MM:SS timer, or nil.
    static func restockLeft() -> Int? {
        let t = Merchant.readLines(Points.grab("dailyShopTimer")).joined()
            .replacingOccurrences(of: "o", with: "0").replacingOccurrences(of: "O", with: "0")
        guard let m = Re.search("(\\d{1,2})\\D*(\\d{2})\\D*(\\d{2})", t),
              let h = Int(m[1] ?? ""), let mi = Int(m[2] ?? ""), let s = Int(m[3] ?? "") else { return nil }
        return h * 3600 + mi * 60 + s
    }

    static func shopUp() -> Bool { Merchant.readLines(Points.grab("dailyShopTitle")).contains { $0.lowercased().contains("daily") } }

    /// (page, card) pairs to look at: pages 1-2 are free, page 3 is VIP on the left and VIP+ on the other two.
    /// A locked card is never clicked (its lock opens a Robux prompt).
    static func cards(vip: Bool, vipPlus: Bool) -> [(Int, Int)] {
        [1, 2].flatMap { p in [1, 2, 3].map { (p, $0) } } + (vip ? [(3, 1)] : []) + (vipPlus ? [(3, 2), (3, 3)] : [])
    }

    /// Standing by Fischl: open his shop and buy every card but the `skip` ones, with Points for the `payPoints` ones
    /// and Coins for the rest. (names bought, seconds till it changes or nil), or nil if it never opened.
    static func shop(skip: [String], payPoints: [String], _ halt: () -> Bool, _ tell: (String) -> Void = { say($0) },
                     vip: Bool = false, vipPlus: Bool = false) -> ([String], Int?)? {
        if !Merchant.openShop(halt, tell) && !shopUp() {
            tell("WARN daily_shop_open_failed")
            return nil
        }
        if !Merchant.nap(1.0, halt) || !shopUp() {
            tell("WARN daily_shop_not_seen")
            Points.leaveDialogue(skip: true)
            return nil
        }
        var bought = [String]()
        let left = restockLeft()
        tell("daily_shop_restock_s=\(left.map(String.init) ?? "None")")
        defer {
            Points.click("dailyShopCloseButton", 0.5)
            Points.leaveDialogue(skip: true)
        }
        for n in 0..<5 {     // it opens on the page it was left on, and a click can be lost: go back until Prev is gone
            if n >= 2 && !Merchant.lit("dailyShopPrevPage") { break }
            Points.click("dailyShopPrevPage", 1.0)
        }
        var on = 1
        for (page, i) in cards(vip: vip, vipPlus: vipPlus) {
            while on < page {
                Points.click("dailyShopNextPage", 1.0)
                on += 1
            }
            guard let at = cardSpot(i), !halt() else { return (bought, left) }
            _ = Merchant.press(at, Game.LIMIT)
            rest(REVEAL_S)
            var seen = "", maybe = [String]()
            for _ in 0..<READS {                        // unclear or numeral lost: a fresh look
                seen = readCard(i)
                maybe = couldBe(seen)
                if maybe.count == 1 { break }
                rest(0.3)
            }
            if maybe.count > 1 {                        // I, II or III lost: the longest that fits the look
                let v = looks(i, maybe), top = v.values.max() ?? 0
                maybe = maybe.filter { (v[$0] ?? 0) >= top - 0.02 }.max { $0.count < $1.count }.map { [$0] } ?? []
            }
            var buy = !maybe.isEmpty && Set(maybe).isDisjoint(with: skip)       // an unclear card is never bought
            let seems = buy ? skipped(i, maybe, skip) : nil                     // misread as another item: looks like a skipped one
            buy = buy && seems == nil
            let pay = !maybe.isEmpty && Set(maybe).isSubset(of: payPoints) ? "Points" : "Coins"
            tell("daily_shop_card page=\(page) card=\(i) read=\"\(seen.replacingOccurrences(of: "\"", with: "'"))\" "
                 + "looks_like=\"\(seems ?? "")\" buy=\(buy) pay=\(pay)")
            if buy && Points.click("dailyShopCard\(pay)[\(i)]", BUY_S) { bought.append(maybe[0]) }
        }
        return (bought, left)
    }
}
