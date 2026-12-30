import Foundation

/// Trips and turns added since 1.4: Abyssal Hunter walks, the obby, Fischl's shop, Daily Quests and the summary.
extension Macro {
    // MARK: Abyssal Hunter, worn for some walks

    /// Abyssal Hunter is on for walks: Abyssal Hunter Walks, or it's your own kept aura.
    func wearsAbyssal() -> Bool { walkAbyssal || Auras.norm(equipAura) == Auras.norm(Macro.ABYSSAL) }

    /// Your own kept aura is Abyssal Hunter and it's on: every walk goes 1.5x as fast.
    func keptAbyssal() -> Bool {
        let same = { (aura: String?) in Auras.norm(aura) == Auras.norm(Macro.ABYSSAL) }
        // an equip can be due with it on (after a swap or a hunt): Roblox's log tells
        return same(equipAura) && (equipDue == nil || same(auraLogged.0))
    }

    /// Put Abyssal Hunter on for a walk. True if it's on (or was cut short: it may have gone on).
    @discardableResult
    func abyssalUp(_ halt: () -> Bool) -> Bool {
        abyssalAt = mono()
        abyssalOn = Equip.equip(Macro.ABYSSAL, halt, { Log.note("equip", $0) }) || halt()
        abyssalAt = mono()
        abyssalRetry = 0
        return abyssalOn
    }

    /// After an Abyssal walk: your own aura back on, or Abyssal off if none is set.
    func abyssalOff(_ halt: () -> Bool) {
        if !abyssalOn || halt() { return }
        if Auras.norm(equipAura) == Auras.norm(Macro.ABYSSAL) {      // your own kept aura: it stays on
            abyssalOn = false
            return
        }
        let say = { (m: String) in Log.note("equip", m) }
        abyssalAt = mono()
        if let kept = equipAura {
            abyssalOn = !Equip.equip(kept, halt, say)
            if !abyssalOn { equipDue = nil }                          // it's on: no second trip for the swap in the log
        } else {
            abyssalOn = !Equip.unequip(Macro.ABYSSAL, halt, say)
        }
        abyssalAt = mono()
        abyssalRetry = abyssalAt + (abyssalOn && !halt() ? 300 : 0)   // a failed one is tried again later, not every pass
    }

    /// Take your kept Abyssal Hunter off for a walk timed without it. The main loop puts it back on. True if it was on.
    @discardableResult
    func keptOff(_ halt: () -> Bool) -> Bool {
        if abyssalOn || !keptAbyssal() { return false }               // on for a walk timed with it: it stays
        abyssalAt = mono()
        equipDue = abyssalAt
        let say = { (m: String) in Log.note("equip", m) }
        if Equip.unequip(Macro.ABYSSAL, halt, say) || (!halt() && Equip.unequip(Macro.ABYSSAL, halt, say)) {
            auraLogged = (nil, wall())                                // off, before the log says so
        }
        return true
    }

    /// The same, and back on right after the walk.
    func keptAside<T>(_ halt: () -> Bool, _ walk: () -> T) -> T {
        let kept = keptOff(halt)
        let out = walk()
        if kept && !halt() { equipTurn() }
        return out
    }

    // MARK: the obby's Basic Blessing

    enum Obby { case arrived, missed, notNow, cannot }

    /// The obby walk for these settings: with Abyssal Hunter it crosses the water, without it goes around.
    private func obbyRoute() -> Fishing.Route {
        if wearsAbyssal() { return fishVip ? RoutesData.OBBY_ABYSSAL : RoutesData.OBBY_ABYSSAL_FREE }
        return fishVip ? RoutesData.OBBY_VIP : RoutesData.OBBY_FREE
    }

    /// Run the Basic Blessing obby from a reset, up to `tries` times until the screen goes black (the blessing taken).
    func obbyRun(_ halt: () -> Bool, _ say: (String) -> Void, tries: Int = Macro.OBBY_TRIES) -> Obby {
        let route = obbyRoute()
        if mono() - obbyAt < Macro.OBBY_REST_S {
            say("obby_skipped reason=\"just run, the blessing is not back yet\"")
            return .notNow
        }
        defer { abyssalOff(halt) }
        if wearsAbyssal() && !abyssalUp(halt) {
            say("obby_skipped reason=\"Abyssal Hunter did not go on\"")
            return .cannot
        }
        if halt() { return .notNow }
        fisher?.lost()
        walked("the obby")
        var out = Obby.missed
        for i in 0..<max(1, tries) {
            if (i > 0 && merchantDue != nil) || !(Fishing.respawn(halt) && Game.alignCamera(halt)) {
                out = .notNow                                         // a go that never starts counts as cut short
                break
            }
            // the screen goes black once the blessing is taken: stop there, the leftover keys would walk on
            var got = Fishing.walk(route, halt, Game.blackedOut)
            let end = mono() + 1.5
            var seen = 0
            while got == .done && mono() < end && !halt() {           // taken on the last step
                seen = Game.blackedOut() ? seen + 1 : 0
                if seen >= 2 { got = .arrived }
                rest(0.1)
            }
            say("obby_run try=\(i + 1)/\(tries) walked=\(got)")
            if got != .cut { obbyAt = mono() }
            if got == .arrived { out = .arrived; break }
            if got == .cut { out = .notNow; break }
        }
        _ = Fishing.respawn(halt)                                     // back to spawn, wherever the walk left it
        return out
    }

    /// Auto Obby Blessing runs in the current biome.
    func blessHere() -> Bool {
        if biomeStop == nil { biomeNow = Grail.currentBiome() }       // nothing watched biomes at Start
        return Macro.runeBiome(biomeNow, ui { $0.blessBiomes }) != nil
    }

    func blessTurn(_ busy: () -> Bool) {
        let every = Double(ui { $0.blessMinutes }) * 60
        let done = obbyRun(busy, { Log.note("bless", $0) })
        if done == .notNow && busy() { return }                       // cut short by a merchant or pop: again after it
        if done == .cannot { notice("Obby blessing skipped: Abyssal Hunter did not go on", Theme.bad, ms: 6000) }
        blessDue = mono() + (done == .notNow ? min(every, Macro.BLESS_RETRY_S) : every)
    }

    // MARK: Fischl's daily shop

    /// Walk to Fischl and buy all but the skipped items; an hour later if the walk or shop failed.
    func fischlTurn(_ busy: () -> Bool) {
        let say = { (m: String) in Log.note("fischl", m) }
        fisher?.lost()
        let (skip, points, plus) = ui { ($0.fischlSkip, $0.fischlPoints, $0.vipPlus) }
        var cut = false
        let got = keptAside(busy) { () -> ([String], Int?)? in
            var out: ([String], Int?)?
            if Fishing.respawn(busy) && Game.alignCamera(busy) && Fishing.walk(fishVip ? Crafter.FISCHL : Crafter.FISCHL_FREE, busy) {
                out = Fischl.shop(skip: Array(skip), payPoints: Array(points), busy, say, vip: fishVip, vipPlus: plus)
            }
            cut = busy()                                              // not one that comes while the aura goes back on
            return out
        }
        guard !cut else { fischlDue = mono(); return }
        guard let (bought, left) = got else {
            fischlDue = mono() + 3600
            say("WARN fischl_failed retry_min=60")
            return
        }
        let wait = left.map { Double($0) + 60 } ?? Macro.FISCHL_EVERY_S
        fischlDue = mono() + wait
        Settings.save(["fischl_at": Int(wall() + wait)])
        say("fischl_done clicked=[\(bought.joined(separator: ","))] next_min=\(Int(wait) / 60)")
        if !bought.isEmpty { tell("Fischl shop", "Bought: " + bought.joined(separator: ", "), Discord.GOOD, "Fischl") }
    }

    // MARK: Daily Quests

    /// New daily quests: rejoin once so the game shows them, then do them before going back to fishing.
    func dailyqNewDay() {
        dailyqSeen = Macro.dailyqToday()
        dailyqDue = 0
        dailyqLook = 0
        if reconnectOn && Game.deeplink(serverLink) != nil {
            Log.note("dailyq", "new_day action=rejoin")
            needRejoin = Macro.DAILYQ_REJOIN
        } else {
            Log.note("dailyq", "new_day action=look reason=\"a rejoin needs Auto reconnect and a private server link\"")
        }
    }

    /// Read Daily Quests and claim the finished ones, then do the ones MMacro can: use (or buy) Lucky and Speed
    /// Potions, run the obby, craft at Stella's. Back soon after to claim them. A failed open waits a while.
    func dailyqTurn(_ busy: () -> Bool) {
        let say = { (m: String) in Log.note("dailyq", m) }
        let found = DailyQuests.visit(busy, say)
        if busy() { return }
        let now = mono()
        dailyqDot = now + Macro.DAILYQ_WAIT_S                         // a dot that stays lit is not looked at every pass
        dailyqDue = now + (found != nil ? Macro.DAILYQ_EVERY_S : Macro.DAILYQ_RETRY_S)
        guard let quests = found else {
            dailyqLook = dailyqDue
            return
        }
        let today = Macro.dailyqToday()
        if dailyqDay != today {                                       // new quests: every task gets its tries again
            dailyqDay = today
            dailyqTries = [:]
        }
        // tries are kept by task: the same quest's name reads a little differently each time
        let todo = quests.compactMap { q -> (DailyQuests.Todo, Int)? in
            guard q.done < q.goal, let t = DailyQuests.task(q.name) else { return nil }
            var most = Macro.DAILYQ_TRIES
            if t == .obby { most = Macro.DAILYQ_OBBY_RUNS }
            if case .wait = t { most = Macro.DAILYQ_WAITS }
            return (dailyqTries["\(t)"] ?? 0) < most ? (t, q.goal - q.done) : nil
        }
        var buys = [(String, Int)](), did = false
        for (t, left) in todo {
            if busy() {                                               // cut off by a merchant or pop: the rest soon
                dailyqDue = now + Macro.DAILYQ_SOON_S
                return
            }
            dailyqTries["\(t)", default: 0] += 1
            switch t {
            case .use(let item):
                did = true
                var used = Potions.use(item, left, busy, say)
                if used == 0 && !Game.inventoryShown() { used = left }     // never opened: that doesn't mean none are left
                closeGuis()
                if used < left { buys.append((item, left - used)) }        // used next visit
            case .wait:
                dailyqDue = min(dailyqDue, now + Macro.DAILYQ_WAIT_S)
            case .obby:
                let start = mono(), got = obbyRun(busy, say)
                if got == .missed {                                   // each walk counts as a go; fish a while before more
                    dailyqTries["\(t)", default: 0] += Macro.OBBY_TRIES - 1
                    dailyqDue = mono() + Macro.DAILYQ_RETRY_S
                } else if got != .cannot {
                    dailyqDue = max(start + Macro.DAILYQ_OBBY_S, mono() + Macro.OBBY_REST_S)
                }
            case .craft(let item):
                did = true
                if dailyqCraft(busy, item, say) { dailyqDue = now + Macro.DAILYQ_SOON_S }
            }
        }
        for (item, n) in buys {                                       // last: a buy trip ends with a cast
            if busy() {
                dailyqDue = now + Macro.DAILYQ_SOON_S
                return
            }
            guard let f = fisher else {
                say("daily_quest_skipped item=\"\(item)\" reason=\"buying needs Auto fishing on\"")
                continue
            }
            if Fishing.affords(item, n) == false {
                say("daily_quest_skipped item=\"\(item)\" n=\(n) reason=\"not enough fish points\"")
                continue
            }
            say("daily_quest_buy item=\"\(item)\" n=\(n)")
            let mine = (f.toBuy, f.bought)                            // the Heavenly Potion's own buy, still owed
            f.buyTrip(busy, item: item, amount: n)
            (f.toBuy, f.bought) = mine
        }
        if did { dailyqDue = min(dailyqDue, mono() + Macro.DAILYQ_SOON_S) }
    }

    /// Walk to Stella and craft `item`; the cauldron's own Auto craft is put back after. True if crafted.
    private func dailyqCraft(_ halt: () -> Bool, _ item: String, _ say: (String) -> Void) -> Bool {
        fisher?.lost()
        atCauldron = true
        let hard = { [unowned self] in Game.ABORT || self.needRejoin != nil }
        var got: String?
        if toCauldron(halt) {
            got = Crafter.autoStart(halt, item, say)
            say("daily_quest_craft item=\"\(item)\" result=\(got ?? "false")")
            // its Auto would take the claimed potions next: off again, even with a merchant waiting
            let n = craftList.count
            let mine = craftStage != nil ? "Heavenly Potion" : n > 0 ? craftList[(craftTurn - 1 + n) % n] : nil
            let cut = Game.INTERRUPT
            Game.INTERRUPT = nil
            if let m = mine {
                if !Crafter.autoBack(hard, m, say) { craftAgain = m }     // still owed: the next cauldron visit does it
            } else {
                say("daily_quest_auto_off item=\"\(item)\" ok=\(Crafter.autoOff(hard, item, say))")
            }
            Game.INTERRUPT = cut
        }
        Crafter.close(hard)
        Points.leaveDialogue(skip: true)
        atCauldron = false
        walked("Daily Quests")
        abyssalOff(halt)
        return got == "crafted"
    }

    // MARK: the summary

    /// Run time, biome, stats and biomes seen: (description, fields).
    func summary() -> (String, [(String, String, Bool)]) {
        var fields = [("Run time", runWall > 0 ? Discord.span(wall() - runWall) : "-", true)]
        if !biomeNow.isEmpty {
            fields.append(("Biome", "\(Discord.baseBiome(biomeNow).pretty) (\(biomeAt > 0 ? Discord.span(wall() - biomeAt) : "-"))", true))
        }
        if let s = stats {
            fields += Stats.layout(s.summary(mono())).0.filter { $0.0 != "Running" }.map { ($0.0, $0.1, true) }
        }
        let seen = Stats.seenSummary().0, n = seen.reduce(0) { $0 + $1.1 }
        if n > 0 {
            fields.append(("Biomes seen (\(n))", seen.prefix(8).map { "\($0.0.pretty) \($0.1)" }.joined(separator: ", "), false))
        }
        return (onMain { phase }, fields)
    }

    /// Send the summary to Discord when it is due. Returns the time it last went.
    func summaryDue(_ last: Double) -> Double {
        let (on, every, hook) = ui { ($0.summaryOn, Double($0.summaryMinutes) * 60, $0.summaryHook) }
        if !on { return mono() }
        if mono() - last < every { return last }
        let (text, fields) = summary()
        Discord.event(hook ? url : "", "Summary", text, Discord.INFO, area: "Summary", fields: fields)
        return mono()
    }
}

/// MMacro's memory in MB, as Activity Monitor shows it: what a leak would grow.
func memoryMB() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let ok = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return ok == KERN_SUCCESS ? Int(info.phys_footprint >> 20) : 0
}
