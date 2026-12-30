import Foundation

/// Auto merchant: teleport to it when it arrives, read its shop with OCR, buy what's on the list (merchant.py).
enum Merchant {
    static let KNOWN_ITEMS = [
        "Void Coin", "Lucky Penny", "Gear A", "Gear B", "Mixed Potion",
        "Lucky Potion", "Lucky Potion L", "Lucky Potion XL",
        "Speed Potion", "Speed Potion L", "Speed Potion XL",
        "Fortune Spoid I", "Fortune Spoid II", "Fortune Spoid III",
        "Random Potion Sack", "Stella's Star", "Stella's Candle",
        "Rune of Wind", "Rune of Frost", "Rune of Rainstorm", "Rune of Hell",
        "Rune of Galaxy", "Rune of Corruption", "Rune of Nothing", "Rune of Everything",
        "Strange Potion I", "Strange Potion II", "Oblivion Potion",
        "Potion of Bound", "Merchant Tracker", "Heavenly Potion",
    ]
    static let SLOTS = 5
    static let TELEPORT_S = 3.0
    static let SHOP_WAIT_S = 8.0
    static let MESSAGE = (0.275, 0.835, 0.725, 0.865)    // the shop's answer line
    static let SHOP = "(?i)[s5$][hn][o0a]p|open"
    static let TIER = "(?i)(?:un)?c[o0]mm[o0]n|r[ao]re|ep[il1]c|legend[ao]ry|myth[il1]c[ao]l"

    /// 'Void Coin x5' per line -> [name: amount], nil means buy them all.
    static func wantedFromText(_ text: String) -> [String: Int?] {
        var out = [String: Int?]()
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmed
            guard !line.isEmpty, let m = Re.match("^(.*?)\\s*(?:[x×]\\s*(\\d+)|\\s(\\d+))?$", line, i: true),
                  let name = m[1]?.trimmed, !name.isEmpty else { continue }
            let n = m[2] ?? m[3]
            out[name] = n.flatMap { Int($0) }
        }
        return out
    }

    static func clean(_ text: String) -> String {
        var t = text.lowercased().replacingOccurrences(of: "1", with: "i").replacingOccurrences(of: "a", with: "o")
        for r in ["common", "uncommon", "rore", "epic", "legendory", "mythicol"] {
            t = t.replacingOccurrences(of: r, with: "")
        }
        return Re.sub("\\s+", " ", Re.sub("[^a-z ]", "", t)).trimmed
    }

    /// How many I's follow `base` (OCR reads II as 11, ll or Il), or nil.
    static func numeral(_ raw: String, _ base: String) -> Int? {
        let t = raw.lowercased()
        guard let r = t.range(of: base, options: .backwards) else { return nil }
        let rest = String(t[r.upperBound...])
        guard let m = Re.match("[\\s.:-]*([1il|]{1,3})(?![a-z]{2})", rest) else { return nil }
        return m[1]?.count
    }

    /// The item a slot's text names, or the closest one (0.8+). I, II and III get counted separately.
    /// What Mari sells; Jester sells the rest (and Lucky and Speed Potions too).
    static let MARI = ["Void Coin", "Lucky Penny", "Mixed Potion", "Lucky Potion", "Lucky Potion L", "Lucky Potion XL", "Speed Potion",
                       "Speed Potion L", "Speed Potion XL", "Fortune Spoid I", "Fortune Spoid II", "Fortune Spoid III", "Gear A", "Gear B"]
    static let RUNES = KNOWN_ITEMS.filter { $0.hasPrefix("Rune of") }
    static let JESTER = KNOWN_ITEMS.filter { !MARI.contains($0) } + ["Lucky Potion", "Speed Potion"]
    /// Quick buy lists per merchant.
    static let PRESETS: [String: [(String, [String])]] = [
        "Mari": [("Rare", ["Void Coin", "Lucky Penny"]),
                 ("Luck", ["Void Coin", "Lucky Penny", "Lucky Potion L", "Lucky Potion XL", "Fortune Spoid I", "Fortune Spoid II",
                           "Fortune Spoid III", "Mixed Potion"]),
                 ("Everything", MARI)],
        "Jester": [("Rare", ["Oblivion Potion", "Heavenly Potion", "Potion of Bound", "Rune of Everything", "Rune of Nothing",
                             "Merchant Tracker"]),
                   ("Runes", RUNES), ("Everything", JESTER)],
    ]

    /// A buy-list name as the shop shows it: "Fortune 2" -> "Fortune II", typos to the real item name.
    static func listName(_ name0: String) -> String {
        var name = name0.split(separator: " ").joined(separator: " ")
        if let m = Re.search("\\s([123])$", name), let n = Int(m[1] ?? "") {
            name = String(name.dropLast()) + String(repeating: "I", count: n)
        }
        return identify(name, KNOWN_ITEMS) ?? name
    }

    static var panelRead = ""            // what the detail panel read last, for a wrong-pick log

    static func identify(_ text: String, _ names: [String]) -> String? {
        let raw = text
        let t = clean(text)
        if t.isEmpty { return nil }
        var name = closest(t, names)
        if let n0 = name, let m = Re.match("^(.*\\S)\\s+(I{1,3})$", n0), let stem = m[1] {
            let base = (stem.split(separator: " ").last.map(String.init) ?? stem).lowercased()
            let n = numeral(raw, base)
            if (n ?? 0) == 0 && raw.lowercased().contains(base) { return nil }    // the numeral was lost
            let ks = [n ?? 0, (n ?? 0) - 1].filter { $0 > 0 }
            let same = ks.map { "\(stem) \(String(repeating: "I", count: $0))" }.filter { names.contains($0) }
            if let s = same.first { name = s }           // one less: the title's | glued on as one more I
        }
        return name
    }

    private static func closest(_ text: String, _ names: [String]) -> String? {
        var best: String?, score = 0.0
        let t = text.replacingOccurrences(of: " ", with: "")
        for name in names.sorted(by: { $0.count > $1.count }) {
            let c0 = clean(name)
            let c = c0.replacingOccurrences(of: " ", with: "")
            if !c0.isEmpty && t.contains(c) { return name }         // OCR is sloppy with spaces
            // the panel title can run into a misread rarity, so the start counts too
            let r = max(SequenceMatcher(c, t).ratio(), SequenceMatcher(c, String(t.prefix(c.count))).ratio())
            if r > score { best = name; score = r }
        }
        return score >= 0.8 ? best : nil
    }

    static func readLines(_ img: RGBImage?) -> [String] {
        guard let img = img, !img.isEmpty else { return [] }
        return OCR.lines(img)
    }

    /// Each line on its own first, then all together.
    static func identifyLines(_ lines: [String], _ names: [String]) -> String? {
        for line in lines { if let item = identify(line, names) { return item } }
        return lines.count > 1 ? identify(lines.joined(separator: " "), names) : nil
    }

    /// Twice the size by default: OCR loses numerals far less often then.
    static func readSlot(_ i: Int, _ scale: Double = 2) -> [String] {
        guard let img = Points.grab("merchantShopItem[\(i)]"), !img.isEmpty else { return [] }
        return readLines(scale > 1 ? img.scaled(scale) : img)
    }

    /// A slot shows the name alone, so read it whole. Nothing at 2x: try 1x.
    static func slotItem(_ i: Int, _ names: [String]) -> String? {
        for scale in [2.0, 1.0] {
            let lines = readSlot(i, scale)
            let item = identify(lines.joined(separator: " "), names) ?? identifyLines(lines, names)
            if item != nil || lines.isEmpty { return item }
        }
        return nil
    }

    static var why = ""                  // the step the last visit failed at, for the webhook

    static func failed(_ reason: String, _ tell: (String) -> Void) -> Bool {
        why = reason
        tell(reason)
        return false
    }

    static func nap(_ seconds: Double, _ halt: () -> Bool) -> Bool {
        let end = mono() + seconds * Game.LIMIT
        while mono() < end {
            if halt() { return false }
            rest(0.02)
        }
        return !halt()
    }

    static func shutInventory() {
        if !Game.closeInventory() && !Game.seesWindows() {
            Points.click("inventoryInvClose", 0.2)              // not recognised at this size, click its X anyway
        }
    }

    /// Search the Inventory for `term` and Use it, only if a result has the item's name colour.
    static func useItem(_ term: String, _ halt: () -> Bool, _ tell: (String) -> Void) -> Bool {
        let what = term.titled
        if Roblox.takeForeground() == nil { return failed("Roblox would not come to the front", tell) }
        if !Game.openByClick("inventory", halt) {
            return !halt() && failed("The Inventory did not open", tell)
        }
        if halt() || !Points.click("inventoryItemsTab", 0.4) {
            return !halt() && failed("The Items tab could not be clicked", tell)
        }
        guard let slot = Game.searchItem(term, tell, halt, { nap($0, halt) }) else {
            let seen = Game.inventoryShown()
            shutInventory()
            return !halt() && failed(seen ? "No \(what) found in the Inventory (none left, or the search failed)"
                                     : "The Inventory went off screen (a cutscene?)", tell)
        }
        if halt() || !Game.pressUse(slot, 0.4, halt) {
            shutInventory()
            return !halt() && failed("The \(what) was found but Use did not take", tell)
        }
        shutInventory()
        return true
    }

    /// Use a Merchant Teleporter, then close the Inventory again.
    static func teleport(_ halt: () -> Bool, _ tell: (String) -> Void) -> Bool {
        if !(useItem("merchant teleporter", halt, tell) && nap(TELEPORT_S, halt)) { return false }
        Points.click("inventoryInvClose", 0.3)          // it can pop back up at the merchant
        Game.parkPointer()
        return !halt()
    }

    /// The shop is up: Purchase lit, and no talk choices over it unless items read too.
    static func shopUp() -> Bool {
        lit("merchantShopPurchaseButton") && (!Points.dialogueUp() || [1, SLOTS].contains { slotItem($0, KNOWN_ITEMS) != nil })
    }

    /// The dialogue choices that read. Picked by what they say: Mari's talk choice is green too.
    static func choices() -> [Selector.Line] {
        guard let b = Points.box("dialogueChoicesFrame") else { return [] }
        let img = Screen.grab(b)
        if img.isEmpty { return [] }
        return OCR.read(img.scaled(2)).filter { !$0.text.trimmed.isEmpty && !Fuzzy.has($0.text, "automatically rejoin") }
            .map { Selector.Line(text: $0.text, x: b.l + Int(Double($0.box.midX) / 2), y: b.t + Int(Double($0.box.midY) / 2)) }
    }

    /// Where the choice saying Shop is, or nil.
    static func shopAt(_ rows: [Selector.Line]) -> (Int, Int)? {
        rows.first { Re.search(SHOP, $0.text) != nil }.map { ($0.x, $0.y) }
    }

    /// Choices up: green and red together, or one that reads Shop (whatever its colour).
    static func asking() -> Bool { Points.dialogueUp() || shopAt(choices()) != nil }

    /// Press slowly (slow PCs and lag): hover, hold, let go.
    static func press(_ at: (Int, Int), _ slow: Double) -> Bool {
        if Roblox.takeForeground() == nil { return false }
        Input.glide(at.0, at.1, settle: 0.15 * slow)
        if !Input.button("left", true) { return false }
        rest(0.05 * slow)
        Input.button("left", false)
        return true
    }

    /// Wait for the talk choices to go. False if they're still up after `seconds` (or on halt).
    static func choicesGone(_ seconds: Double, _ halt: () -> Bool) -> Bool {
        let end = mono() + seconds * Game.LIMIT
        while asking() {
            if mono() > end || !nap(0.1, halt) { return false }
        }
        return true
    }

    /// Talk, skip the text, click the green Open Shop choice. Each try slower than the last, four tries.
    static func openShop(_ halt: () -> Bool, _ tell: (String) -> Void = { say($0) }) -> Bool {
        var lost = 0
        for go in 1...4 {
            if halt() { return false }
            if go > 1 && shopUp() { return true }           // a late click opened it after all
            if go == 1 || !asking() {                       // first E always: scenery can look like the choices
                _ = Input.keyDown("e")
                rest(0.1)
                Input.keyUp("e")
                if !nap(1.0 * Double(go), halt) { return false }
            }
            var up = false
            for _ in 0..<3 {
                if asking() { up = true; break }            // choices up: a click could pick one
                Points.click("dialogueSkipDialogue", 0.3)
            }
            if !up {
                let rows = choices()
                if rows.count <= 1 && shopAt(rows) == nil { // a thank-you (a delivery handed in) ends on a lone choice
                    Points.click("dialogueChoice[1 of 1]", 0.3)
                }
            }
            if !nap(0.8 * Double(go), halt) { return false }
            let rows = choices()
            var at = shopAt(rows)
            if at == nil && rows.isEmpty && Points.dialogueUp() { at = Points.choice("green") }   // nothing reads: go by colour
            if at == nil && !rows.isEmpty {                 // never click a talk choice: leave and talk again
                tell("WARN open_shop_wrong_choice attempt=\(go)/4 read=\"" + rows.map { $0.text }.joined(separator: " / ")
                    .replacingOccurrences(of: "\"", with: "'").prefixed(120) + "\"")
                if !Points.skipTalk(tell, halt: halt) { Points.leaveDialogue() }
                continue
            }
            guard let spot = at else {
                tell("WARN open_shop_choice_missing attempt=\(go)/4")
                continue
            }
            _ = press(spot, Game.LIMIT * Double(go))
            if !choicesGone(1.5 * Double(go), halt) {
                if halt() { return false }
                if shopUp() { return true }                 // opened under something that looks like choices
                lost += 1
                tell("WARN open_shop_click_lost attempt=\(go)/4")
                continue
            }
            Points.leaveDialogue()
            return nap(0.5, halt)
        }
        if lost > 0 { return failed("Open Shop was clicked \(lost) times but the shop never opened", tell) }
        return failed("Pressed E 4 times but the Open Shop choice never came up (the teleport missed, "
                      + "the merchant left, or it was too far away)", tell)
    }

    /// [slot: item] once the shop has faded in, with a second look at the rest.
    static func readShop(_ names: [String], _ halt: () -> Bool) -> [Int: String] {
        let end = mono() + SHOP_WAIT_S * Game.LIMIT
        var k = 0
        while slotItem(k % SLOTS + 1, names) == nil {           // it comes up 1-3 s after Shop
            k += 1
            if mono() > end || !nap(0.1, halt) { break }
        }
        if !nap(0.6, halt) { return [:] }
        var found = [Int: String]()
        for _ in 0..<2 {
            for i in 1...SLOTS {
                if found[i] != nil || halt() { continue }
                if let item = slotItem(i, names) { found[i] = item }
            }
            if found.count == SLOTS || !nap(0.3, halt) { break }
        }
        return found
    }

    /// The name in the panel's 'Name | Tier'. OCR can glue the | onto the name as I, l, 1 or T.
    static func title(_ lines: [String]) -> String {
        let text = lines.joined(separator: " ")
        guard let m = Re.search(TIER, text) else { return text }
        let head = (text as NSString).substring(to: m.start)
        let name = Re.sub("[^\\w\\s|]", "", head).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        if let last = name.last, "|I1T".contains(last) { return String(name.dropLast()) }
        return name
    }

    /// What the detail panel says is picked, i.e. what Purchase would buy.
    static func selected(_ names: [String], _ scale: Double = 1) -> String? {
        guard let img0 = Points.grab("merchantShopproductDetailPanel"), !img0.isEmpty else { return nil }
        let img = img0.crop(0, 0, img0.width, max(1, img0.height * 3 / 10))
        let lines = readLines(scale > 1 ? img.scaled(scale) : img)
        panelRead = lines.joined(separator: " / ")
        return identify(title(lines), names) ?? identifyLines(lines, names)
    }

    /// A shop button's white text is showing, with no dark veil over it.
    static func lit(_ name: String) -> Bool {
        guard let img = Points.grab(name), !img.isEmpty else { return false }
        var n = 0
        for i in 0..<img.count where min(img.px[i * 3], img.px[i * 3 + 1], img.px[i * 3 + 2]) > 200 { n += 1 }
        return Double(n) / Double(img.count) >= 0.01
    }

    /// The shop's answer line and its green and red text pixels.
    static func answerBand() -> (RGBImage, Mask, Mask) {
        let rgb = Screen.grab(Game.clientBox(MESSAGE))
        let g = Mask(rgb) { r, g, b in g > 200 && r < 120 && b < 120 }
        let r = Mask(rgb) { r, g, b in r > 200 && g < 120 && b < 120 }
        return (rgb, g, r)
    }

    static func wait(_ test: () -> Bool, _ seconds: Double, _ halt: () -> Bool) -> Bool {
        let end = mono() + seconds * Game.LIMIT
        while !test() {
            if halt() || mono() > end { return false }
            rest(0.1)
        }
        return true
    }

    private static func newly(_ now: Mask, _ before: Mask, rows: Range<Int>? = nil) -> Int {
        guard now.width == before.width, now.height == before.height else { return now.sum() }
        var n = 0
        let ys = rows ?? 0..<now.height
        for y in ys { for x in 0..<now.width where now[x, y] && !before[x, y] { n += 1 } }
        return n
    }

    /// Wait for a new answer line: "good", "sold", "poor", "limit", "error" or nil. Only newly lit pixels count.
    static func answer(_ before: (RGBImage, Mask, Mask), _ halt: () -> Bool) -> String? {
        let (_, g0, r0) = before
        let start = mono()
        var idle = 0
        while true {
            let (_, g, r) = answerBand()
            if Double(newly(g, g0) + newly(r, r0)) > 20 + 0.05 * Double(g0.sum() + r0.sum()) { break }
            let late = mono() - start
            idle = late > 1.0 * Game.LIMIT && lit("merchantShopPurchaseButton") ? idle + 1 : 0
            if idle >= 2 || late > 6.0 * Game.LIMIT || halt() { return nil }   // no veil either: the click was lost
            rest(0.1)
        }
        if !nap(0.35, halt) { return nil }                      // it grows in over 0.3 s
        let (rgb, g, r) = answerBand()
        let h = rgb.height
        let band = rgb.crop(0, h / 10, rgb.width, h * 9 / 10)
        let text = Re.sub("[^a-z]", "", readLines(band).joined().lowercased()).replacingOccurrences(of: "a", with: "o")
        for (word, kind) in [("error", "error"), ("internol", "error"), ("ldout", "sold"), ("enou", "poor"),
                             ("dont", "poor"), ("lreody", "limit"), ("purch", "good")] where text.contains(word) {
            return kind
        }
        let rows = (h / 10)..<(h * 9 / 10)
        return newly(g, g0, rows: rows) > newly(r, r0, rows: rows) ? "good" : "error"
    }

    /// Set the amount (nil = Set to Max), Purchase, read the answer. "off": Purchase never lit up.
    static func purchase(_ amount: Int?, _ halt: () -> Bool) -> String? {
        if !wait({ lit("merchantShopPurchaseButton") }, 8.0, halt) { return halt() ? nil : "off" }   // still loading
        if let n = amount {
            Points.click("merchantShopPurchaseAmountBox", 0.15)
            Input.wipe(4)                                // it clears on focus, and holds a few digits at most
            Input.typeTerm(String(n), clear: false)
        } else {
            Points.click("merchantShopSetToMaxButton", 0.15)
        }
        let before = answerBand()
        if halt() || !Points.click("merchantShopPurchaseButton", 0.3) { return nil }
        return answer(before, halt)
    }

    /// The amount box after Set to Max: the stock left. Its 1 can read as 7: the smaller wins.
    static func boxNumber() -> Int {
        guard let img = Points.grab("merchantShopPurchaseAmountBox"), !img.isEmpty else { return 0 }
        var reads = [Int]()
        for im in [img, img.scaled(2)] {
            let digits = Re.sub("\\D", "", readLines(im).joined().replacingOccurrences(of: "O", with: "0"))
            if let n = Int(digits.prefix(18)) { reads.append(n) }
        }
        return reads.min() ?? 0
    }

    /// Pick the slot, set the amount, Purchase. Checks the panel first: a lost click would buy the last pick.
    static func buy(_ slot: Int, _ item: String, _ amount: Int?, _ names: [String], _ halt: () -> Bool,
                    _ tell: (String) -> Void = { say($0) }) -> Bool {
        if halt() { return false }
        if !Points.click("merchantShopItem[\(slot)]", 0.2) {
            tell("WARN buy_skipped item=\"\(item)\" slot=\(slot) reason=slot_click_failed")
            return false
        }
        var shown: String?
        for k in 0..<3 {
            shown = selected(names, Double(1 + k % 2))          // 1x and 2x misread different numerals
            if shown == item || halt() { break }
            Points.click("merchantShopItem[\(slot)]", 0.3)
        }
        if shown != item {
            Screen.screenshot("shop_pick.png")
            tell("WARN buy_skipped item=\"\(item)\" slot=\(slot) reason=wrong_pick shown=\"\(shown ?? "unreadable")\" "
                 + "read=\"\(panelRead.replacingOccurrences(of: "\"", with: "'").prefixed(120))\" shot=shop_pick.png")
            return false
        }
        var n = amount, left = amount, retries = 1, bought = false     // left: still to buy, nil = all of it
        while !halt() {
            let got = purchase(n, halt)
            tell("purchase_result item=\"\(item)\" amount=\(n.map { "\($0)" } ?? "max") result=\(got ?? "none")")
            if got == "good" {
                bought = true
                if n == left { break }                  // all of it (nil: Set to Max took the stock)
                left = left.map { $0 - (n ?? 0) }
                let half = (n ?? 0) / 2
                n = min(half, left ?? 1_000_000)        // the last try was too dear: keep halving
                if (n ?? 0) < 1 { break }
            } else if got == "poor" {                   // not enough money: halve
                n = min(boxNumber(), n ?? 1_000_000) / 2       // the count must drop, whatever the box reads
                if (n ?? 0) < 1 { break }
            } else if got == "error" && n != 1 && retries < 1 {    // refused twice: some items (Lucky Penny) sell one at a time
                n = max(1, min(boxNumber(), n ?? 1_000_000) / 2)
            } else if got == "sold" || got == "limit" || retries < 1 {   // one more go for a lost click
                break
            } else {
                retries -= 1
            }
        }
        if !bought { tell("WARN buy_failed item=\"\(item)\"") }
        return bought
    }

    enum Visit {
        case noTeleport                      // the teleport didn't happen
        case noShop                          // the shop never opened
        case done([Int: String], [String])   // what it sells, what was bought
    }

    /// Teleport, read the shop, buy.
    static func collect(_ merchant: String, _ wantedIn: [String: Int?], _ halt: () -> Bool,
                        _ tell: (String) -> Void = { say($0) }) -> Visit {
        why = ""
        tell("merchant_arrived merchant=\"\(merchant)\" action=teleport")
        if !teleport(halt, tell) { return .noTeleport }
        if !openShop(halt, tell) {
            tell("WARN shop_open_failed merchant=\"\(merchant)\"")
            return .noShop
        }
        var wanted = [String: Int?]()
        for (n, a) in wantedIn { wanted[listName(n)] = a }      // 'heavenly potion' -> Heavenly Potion
        let names = KNOWN_ITEMS + wanted.keys.filter { !KNOWN_ITEMS.contains($0) }
        let found = readShop(names, halt)
        tell("shop_read merchant=\"\(merchant)\" n=\(found.count) items=["
             + found.sorted { $0.key < $1.key }.map { "\($0.key)=\"\($0.value)\"" }.joined(separator: ",") + "]")
        for i in 1...SLOTS where found[i] == nil && !halt() {
            let text = readSlot(i).joined(separator: " ")
            if !text.isEmpty {
                tell("WARN shop_unknown merchant=\"\(merchant)\" slot=\(i) read=\"\(text.replacingOccurrences(of: "\"", with: "'"))\"")
            }
        }
        if !found.values.contains(where: { wanted[$0] != nil }) {
            tell("buy_list_absent wanted=[\(wanted.keys.joined(separator: ","))]")
        }
        var bought = [String]()
        for (slot, item) in found.sorted(by: { $0.key < $1.key }) {
            guard let entry = wanted[item] else { continue }
            if buy(slot, item, entry, names, halt, tell) {     // all names: a slot can be misread
                bought.append(entry.map { "\(item) x\($0)" } ?? item)
            }
        }
        return .done(found, bought)
    }

    static func closeShop() {
        for _ in 0..<3 {                                    // a lost click on the small X leaves the shop up
            Points.click("merchantShopCloseButton", 0.2)
            rest(0.6)
            if !lit("merchantShopPurchaseButton") && !([1, SLOTS].contains { slotItem($0, KNOWN_ITEMS) != nil }) { break }
        }
        Points.leaveDialogue(skip: true)                    // the dialogue can outlive the shop
    }
}
