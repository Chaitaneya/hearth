import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = Store.shared
    private var fire: FireplaceController!
    private var tree: TreeController!
    private var cat: CatController!
    private var snow: SnowController!
    private var warmTimer: Timer?
    private var paused = false
    private var statusItem: NSStatusItem!
    private var sleepWatcher: SleepWatcher!
    private var observers: [NSObjectProtocol] = []
    private var panels: [PetPanel] { [tree.panel, fire.panel, cat.panel] }

    func applicationDidFinishLaunching(_ note: Notification) {
        Art.scale = max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
        UI.k = store.small ? 2.0 / 3.0 : 1
        CatArt.coat = CatArt.coat(store.catCoat)

        tree = TreeController()
        fire = FireplaceController()
        cat = CatController()

        placeWindows()
        cat.target = { [unowned self] in self.catTarget() }
        cat.fireCenterX = { [unowned self] in self.fire.panel.frame.minX + (FireGeo.o.x + 90) * UI.k }
        fire.onMoveBegan = { [unowned self] in self.cat.fireStartedMoving() }
        fire.onMoveEnded = { [unowned self] in
            self.cat.goToFire(after: 0.35)
            if let s = self.fire.panel.screen { self.snow.fit(to: s) }      // the snow follows the fire to another display
        }
        fire.onBlaze = { [unowned self] in self.cat.startle() }
        cat.onGrumpy = { [unowned self] in
            Toast.show(self.snow.hasSnowman ? "The cat is getting grumpy. Let her rest, or she might take it out on your snowman."
                                            : "The cat is getting grumpy. Let her rest for a bit.",
                       icon: nil, near: self.cat.panel.frame, level: self.level(+2))
        }
        cat.onRampage = { [unowned self] in self.catRampage() }
        tree.onOpen = { [unowned self] wrapped, frame in
            let gift = BigFire.shared.asItIsNow(wrapped)
            if let m = gift.mission {
                if let id = m.noteID { self.openNote(id: id, near: frame) }
                else if m.isReveal { self.openReveal(circle: m.circle, near: frame) }
                else { self.openMission(circle: m.circle, loop: m.loop, near: frame) }
                return
            }
            self.store.recordOpen()
            QuoteCard.show(note: Quotes.note(for: gift), gift: gift, near: frame, level: self.level(+2))
        }

        setupSnow()
        for p in panels { MouseRouter.shared.register(p) }
        MouseRouter.shared.register(snow.panel)
        applyLevel()
        fire.setCalm(store.calm)
        tree.setCalm(store.calm)
        if !store.hidden { showAll() }
        startWarmClock()
        MouseRouter.shared.start()
        setupStatusItem()
        observeSystem()

        setupSecretSanta()
        BigFire.shared.start()
        sleepWatcher = SleepWatcher { [weak self] secs in self?.santaVisit(slept: secs) }
        scheduleReturn()

        // Cat strolls in on launch.
        let t = catTarget()
        let vf = (fire.panel.screen ?? NSScreen.main!).visibleFrame
        let onRight = t.x > fire.panel.frame.minX + (FireGeo.o.x + 30) * UI.k
        let startX = onRight ? t.x + 190 * UI.k : t.x - 190 * UI.k
        cat.place(at: P(min(max(startX, vf.minX), vf.maxX - CatGeo.size.width * UI.k), t.y))
        cat.goToFire(after: 1.0)

        if !store.welcomed {
            store.welcomed = true
            after(4.5) { [weak self] in self?.santaVisit(slept: 0, forceRarity: .rare) }
        }
    }

    // MARK: Layout

    private func placeWindows() {
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let k = UI.k
        let defFire = P(vf.maxX - 560 * k, vf.minY + 6)
        let defTree = P(vf.maxX - 262 * k, vf.minY + 6)
        fire.panel.setFrameOrigin(validated(store.origin("fire"), size: fire.panel.frame.size) ?? defFire)
        tree.panel.setFrameOrigin(validated(store.origin("tree"), size: tree.panel.frame.size) ?? defTree)
        // prefer the cosy side between the fire and the tree
        let catSaved = validated(store.origin("cat"), size: cat.panel.frame.size)
        let side = catSaved?.x ?? (tree.panel.frame.midX >= fire.panel.frame.midX ? fire.panel.frame.maxX : fire.panel.frame.minX - cat.panel.frame.width)
        cat.place(at: P(side, fire.panel.frame.minY))
        cat.place(at: catTarget())
    }

    private func validated(_ p: CGPoint?, size: CGSize) -> CGPoint? {
        guard let p else { return nil }
        let r = CGRect(origin: p, size: size).insetBy(dx: size.width * 0.3, dy: size.height * 0.3)
        return NSScreen.screens.contains { $0.frame.intersects(r) } ? p : nil
    }

    private func catTarget() -> CGPoint {
        let f = fire.panel.frame
        let vf = (fire.panel.screen ?? NSScreen.main!).visibleFrame
        let k = UI.k
        let rightX = f.minX + (FireGeo.o.x + 172 - CatGeo.size.width / 2) * k
        let leftX = f.minX + (FireGeo.o.x + 8 - CatGeo.size.width / 2) * k
        var right = cat.panel.frame.midX >= f.minX + (FireGeo.o.x + 90) * k
        if right && rightX + (CatGeo.size.width - 14) * k > vf.maxX { right = false }
        if !right && leftX + 14 * k < vf.minX { right = true }
        return P(right ? rightX : leftX, f.minY + (FireGeo.o.y + 2 - CatGeo.feetY) * k)
    }

    private func level(_ offset: Int = 0) -> NSWindow.Level {
        let base = store.onTop ? NSWindow.Level.floating.rawValue : Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        return NSWindow.Level(rawValue: base + offset)
    }

    private func applyLevel() {
        FX.level = level(+1)
        snow.panel.level = level(-1)
        tree.panel.level = level()
        fire.panel.level = level()
        cat.panel.level = level(1)
    }

    private func showAll() {
        if !snow.isOff { snow.panel.orderFrontRegardless() }
        tree.panel.orderFrontRegardless()
        fire.panel.orderFrontRegardless()
        cat.panel.orderFrontRegardless()
    }

    // MARK: Santa

    func santaVisit(slept: Double, forceRarity: Rarity? = nil) {
        guard !store.hidden else { return }
        BigFire.shared.beforeSleigh { [weak self] in self?.flySleigh(slept: slept, forceRarity: forceRarity) }
    }

    /// Tests only: open a gift under the tree as if it were clicked.
    func openForTest(_ id: UUID) -> Bool { tree.open(gift: id) }

    private func flySleigh(slept: Double, forceRarity: Rarity?) {
        guard !store.hidden else { return }
        let count = slept >= 5 * 3600 ? 2 : 1
        var gifts: [Gift] = []
        var used = Set(store.gifts.map(\.slot))
        for _ in 0..<count {
            guard let slot = [4, 5, 3, 6, 2, 0, 1].first(where: { !used.contains($0) }) else { break }
            used.insert(slot)
            let roll = Double.random(in: 0..<1)
            let legendary = slept >= 6 * 3600 ? 0.12 : 0.04
            let rarity: Rarity = forceRarity ?? (roll < legendary ? .legendary : (roll < legendary + 0.18 ? .rare : .common))
            // Strangers' wishes from the Big Fire, or Santa's own note if none are waiting. Legendary ones and the welcome
            // gift are always his.
            let fromSanta = rarity == .legendary || forceRarity != nil
            gifts.append(Gift(seed: UInt64.random(in: 1...UInt64.max), rarity: rarity, arrived: Date(), slot: slot,
                              sleptSeconds: slept, sender: fromSanta ? nil : BigFire.shared.next()))
        }
        SantaFlyover.fly(over: tree.panel, drops: gifts.count) { [weak self] k in
            guard let self, k < gifts.count else { return }
            self.store.addGift(gifts[k])
            self.tree.addGift(gifts[k], animated: true)
        }
    }

    // MARK: Power & visibility

    private func observeSystem() {
        let nc = NSWorkspace.shared.notificationCenter
        for (name, paused) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false),
                               (NSWorkspace.sessionDidResignActiveNotification, true), (NSWorkspace.sessionDidBecomeActiveNotification, false)] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.setPaused(paused)
                    if !paused { SecretSanta.shared.sync(); BigFire.shared.look() }          // woke or unlocked: check for missions and wishes
                }
            })
        }
        for p in panels {
            observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: p, queue: .main) { n in
                MainActor.assumeIsolated {
                    guard let w = n.object as? NSWindow, let root = w.contentView?.layer else { return }
                    w.occlusionState.contains(.visible) ? L.resume(root) : L.pause(root)
                }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rescueOffscreen() }
        })
    }

    private func setPaused(_ paused: Bool) {
        self.paused = paused
        for p in panels { if let r = p.contentView?.layer { paused ? L.pause(r) : L.resume(r) } }
        snow.setPaused(paused || store.hidden)
    }

    // MARK: Secret Santa (Connect my Mac)

    private func setupSecretSanta() {
        let santa = SecretSanta.shared
        santa.onNewGifts = { [unowned self] missions, reveals, notes in self.deliverGifts(missions: missions, reveals: reveals, notes: notes) }
        santa.onKeychainAsk = { [unowned self] in
            Toast.show("macOS will ask about Hearth’s keychain one last time. Click Allow: updates won’t ask again.",
                       icon: nil, near: self.cat.panel.frame, level: self.level(+2))
        }
        santa.onDisconnected = { [unowned self] in
            Toast.show("This Mac was disconnected from Secret Santa.", icon: nil, near: self.cat.panel.frame, level: self.level(+2))
        }
        santa.start()
    }

    /// hearth://connect?code=… from the website's "Connect my Mac".
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if let code = SecretSanta.code(from: url) { connect(code: code) }
        }
    }

    private func connect(code: String) {
        Task { @MainActor in
            do {
                let name = try await SecretSanta.shared.connect(code: code)
                let hi = name.map { "Connected! Hi \($0) 👋" } ?? "Connected! 👋"
                Toast.show("\(hi) Your missions will arrive here on draw day.", icon: nil, near: self.cat.panel.frame, level: self.level(+2))
                self.cat.goToFire(after: 0)
            } catch let e as SantaError {
                self.alert("Couldn’t connect this Mac", e.message)
            } catch {
                self.alert("Couldn’t connect this Mac", SantaError.offline.message)
            }
        }
    }

    /// The sleigh brings Secret Santa gifts in one special flyover: a red gift per mission (draw day), an envelope per
    /// note from your Santa (mornings), and a gold one per revealed circle (exchange day: who your Santa was).
    private func deliverGifts(missions: [(SantaCircle, SantaMission)], reveals: [SantaCircleMissions], notes: [(SantaCircleMissions, SantaNote)]) {
        guard !store.hidden, !paused else { return }              // they'll come at the next sync
        let swap = SecretSanta.retarget(store.gifts, for: missions)
        if !swap.moved.isEmpty {
            store.gifts = swap.gifts
            store.deliveredMissions += swap.moved
        }
        let missions = swap.rest
        var used = Set(store.gifts.map(\.slot))
        var gifts: [Gift] = []
        var wanted: [(key: String, ref: MissionRef, noRoom: String)] = missions.map { c, m in
            let key = SecretSanta.key(c, m)
            return (key, MissionRef(circle: c.id, loop: m.loop, key: key),
                    "Your Secret Santa mission is here! Open it from the menu: Secret Santa → \(m.giftee.name).")
        }
        wanted += reveals.map { cm in
            let key = SecretSanta.revealKey(cm)
            return (key, MissionRef(circle: cm.circle.id, loop: 0, key: key),
                    "Exchange day! See who your Secret Santa was in the menu: Secret Santa → \(cm.circle.name).")
        }
        // envelopes first: they're flat, so they take the front spots; boxes are tall enough to show from the back row
        wanted = notes.map { cm, n in
            let key = SecretSanta.noteKey(n)
            return (key, MissionRef(circle: cm.circle.id, loop: n.loop, key: key),
                    "A note from your Secret Santa came by sleigh. Read it from the menu: Secret Santa → \(cm.circle.name).")
        } + wanted
        for w in wanted {
            guard !store.gifts.contains(where: { $0.mission?.key == w.key }) else { continue }
            guard let slot = [4, 5, 3, 6, 2, 0, 1].first(where: { !used.contains($0) }) else {
                // no room under the tree: it's still in the menu
                store.deliveredMissions.append(w.key)
                Toast.show(w.noRoom, icon: nil, near: tree.panel.frame, level: level(+2))
                continue
            }
            used.insert(slot)
            gifts.append(Gift(seed: UInt64.random(in: 1...UInt64.max), rarity: w.ref.isNote ? .rare : .legendary, arrived: Date(), slot: slot,
                              sleptSeconds: 0, sender: nil, mission: w.ref))
        }
        guard !gifts.isEmpty else { return }
        let refs = gifts.compactMap(\.mission)
        let anyNote = refs.contains { $0.isNote }
        let anyReveal = refs.contains { $0.isReveal }
        let anyMission = refs.contains { !$0.isNote && !$0.isReveal }
        // Kept the moment the sleigh sets off, not when each one lands: a sync during the flight (connecting, wake,
        // "Sync Now") must not send the same gifts again, and a gift isn't lost if Hearth quits mid-flight.
        for g in gifts {
            store.addGift(g)
            if let key = g.mission?.key { store.deliveredMissions.append(key) }
        }
        after(25) { [weak self] in            // if a drop never happened (hidden mid-flight), they're under the tree anyway
            guard let self else { return }
            for g in gifts where self.store.gifts.contains(where: { $0.id == g.id }) { self.tree.addGift(g, animated: false) }
        }
        SantaFlyover.fly(over: tree.panel, drops: gifts.count) { [weak self] k in
            guard let self, k < gifts.count, self.store.gifts.contains(where: { $0.id == gifts[k].id }) else { return }
            self.tree.addGift(gifts[k], animated: true)
            if k == 0 {
                let say = anyReveal ? (anyMission || anyNote ? "The sleigh brought Secret Santa gifts! 🎅 The gold one: who your Santa was."
                                                             : "Exchange day! 🎁 Open the gold gift to see who your Secret Santa was.")
                        : anyMission ? (anyNote ? "The sleigh brought your Secret Santa mission, and a note! 🎅"
                                                : "The sleigh brought your Secret Santa mission! 🎅 Open the red gift.")
                        : "A note came by sleigh ✉️ Open the envelope under the tree."
                Toast.show(say, icon: nil, near: self.tree.panel.frame, level: self.level(+2))
            }
        }
    }

    private func openNote(id: String, near frame: CGRect) {
        guard let (cm, n) = SecretSanta.shared.last?.note(id: id) else {
            alert("This note isn’t here any more", "Notes from a Santa you turned off, or a note you reported, don’t show. Hearth checks again at the next sync.")
            SecretSanta.shared.sync(force: true)
            return
        }
        MissionCard.showNote(cm.forNotes(under: store.gifts), n, near: frame, level: level(+2))
    }

    private func openReveal(circle: String, near frame: CGRect) {
        guard let cm = SecretSanta.shared.last?.reveal(circle: circle) else {
            alert("This reveal changed", "Your circle changed since this gift arrived. Hearth will check again at the next sync.")
            SecretSanta.shared.sync(force: true)
            return
        }
        MissionCard.showReveal(cm, near: frame, level: level(+2))
    }

    private func openMission(circle: String, loop: Int, near frame: CGRect) {
        guard let s = SecretSanta.shared.last, let (c, m) = s.mission(circle: circle, loop: loop) else {
            alert("This mission changed", "Your circle changed after names were drawn, so this gift is out of date. Hearth will bring the new one at the next sync.")
            SecretSanta.shared.sync(force: true)
            return
        }
        let total = s.missions.first { $0.circle.id == circle }?.missions.count ?? 1
        MissionCard.show(circle: c, mission: m, total: total, near: frame, level: level(+2))
        SecretSanta.shared.markOpened(circle: circle, loop: loop)
    }

    private func addSecretSantaMenu(_ menu: NSMenu) {
        let item = NSMenuItem(title: "Secret Santa", action: nil, keyEquivalent: "")
        let sm = NSMenu()
        let santa = SecretSanta.shared
        if !santa.isConnected {
            let info = NSMenuItem(title: "Connect this Mac to get your missions here", action: nil, keyEquivalent: "")
            info.isEnabled = false
            sm.addItem(info)
            add(sm, "Connect on the Website…", #selector(openConnectPage), key: "")
            add(sm, "Enter Connect Code…", #selector(enterCode), key: "")
        } else {
            let who = NSMenuItem(title: "Connected" + (store.santaName.map { " as \($0)" } ?? ""), action: nil, keyEquivalent: "")
            who.isEnabled = false
            sm.addItem(who)
            let s = santa.last
            if let s, !s.circles.isEmpty {
                sm.addItem(.separator())
                for c in s.circles {
                    let missions = s.missions.first { $0.circle.id == c.id }?.missions ?? []
                    if let r = s.reveal(circle: c.id), !(r.santas ?? []).isEmpty {
                        let names = r.santaNames
                        // while the gold gift is still wrapped under the tree, the menu doesn't give it away either
                        let said = r.wrappedReveal(in: store.gifts) != nil ? "open the gold gift 🎁"
                                 : names.isEmpty ? "your Santa stays a mystery ✨"
                                 : names.count > 1 ? "your Santas were \(SecretSanta.together(names)) 🎉" : "your Santa was \(names[0]) 🎉"
                        let i = NSMenuItem(title: "\(c.name) · \(said)", action: #selector(openRevealFromMenu(_:)), keyEquivalent: "")
                        i.target = self
                        i.representedObject = c.id
                        sm.addItem(i)
                    }
                    if missions.isEmpty {
                        let when = c.status == "open" ? "names drawn \(SantaFormat.day(c.draw_at, zone: c.timezone))"
                                 : c.status == "revealed" ? "the exchange is over" : "waiting for the sleigh"
                        let i = NSMenuItem(title: "\(c.name) · \(when)", action: nil, keyEquivalent: "")
                        i.isEnabled = false
                        sm.addItem(i)
                    } else {
                        let cm = s.missions.first { $0.circle.id == c.id }
                        for m in missions {
                            let i = NSMenuItem(title: "\(c.name) · you’re gifting \(m.giftee.name)", action: #selector(openMissionFromMenu(_:)), keyEquivalent: "")
                            i.target = self
                            i.representedObject = [c.id, String(m.loop)]
                            sm.addItem(i)
                            guard cm?.isBeforeExchange == true else { continue }
                            // your desk: the gift, and today's note
                            let ready = NSMenuItem(title: "I Have \(m.giftee.name)’s Gift", action: #selector(toggleGiftReady(_:)), keyEquivalent: "")
                            ready.target = self
                            ready.state = m.gift_ready == true ? .on : .off
                            ready.indentationLevel = 1
                            ready.representedObject = [c.id, String(m.loop)]
                            sm.addItem(ready)
                            let write = NSMenuItem(title: m.notes_off == true ? "\(m.giftee.name) Turned Off Notes"
                                                   : m.note_today != nil ? "Change Today’s Note to \(m.giftee.name)…" : "Write to \(m.giftee.name)…",
                                                   action: m.notes_off == true ? nil : #selector(writeFromMenu(_:)), keyEquivalent: "")
                            write.target = self
                            write.isEnabled = m.notes_off != true
                            write.indentationLevel = 1
                            write.representedObject = [c.id, String(m.loop)]
                            sm.addItem(write)
                        }
                        // notes your Santa sent you
                        if let latest = cm?.notes?.first {
                            let n = cm?.notes?.count ?? 1
                            let i = NSMenuItem(title: "\(c.name) · \(n == 1 ? "a note" : "\(n) notes") from your Santa ✉️", action: #selector(openNoteFromMenu(_:)), keyEquivalent: "")
                            i.target = self
                            i.representedObject = latest.id
                            sm.addItem(i)
                        }
                        for loop in cm?.muted_loops ?? [] where cm?.isBeforeExchange == true {
                            let i = NSMenuItem(title: "Turn Notes from \(c.gifts > 1 ? "Secret Santa #\(loop)" : "Your Santa") Back On", action: #selector(unmuteFromMenu(_:)), keyEquivalent: "")
                            i.target = self
                            i.indentationLevel = 1
                            i.representedObject = [c.id, String(loop)]
                            sm.addItem(i)
                        }
                    }
                }
            } else {
                let none = NSMenuItem(title: "No circles yet", action: nil, keyEquivalent: "")
                none.isEnabled = false
                sm.addItem(none)
            }
            sm.addItem(.separator())
            add(sm, "Sync Now", #selector(syncNow), key: "")
            add(sm, "Open My Circles on the Website", #selector(openMissionPage), key: "")
            add(sm, "Disconnect This Mac…", #selector(disconnectMac), key: "")
        }
        item.submenu = sm
        menu.addItem(item)
    }

    private func addBigFireMenu(_ menu: NSMenu) {
        let item = NSMenuItem(title: "The Big Fire", action: nil, keyEquivalent: "")
        let sm = NSMenu()
        let n = BigFire.shared.waiting.count
        let info = NSMenuItem(title: !BigFire.shared.isOn ? "Only Santa’s own notes come by sleigh"
                              : n == 0 ? "No strangers’ wishes waiting for the sleigh"
                              : "\(n) wish\(n == 1 ? "" : "es") from strangers waiting for the sleigh", action: nil, keyEquivalent: "")
        info.isEnabled = false
        sm.addItem(info)
        sm.addItem(.separator())
        add(sm, "Leave Your Own Wish…", #selector(openFirePage), key: "")
        add(sm, "Bring Me Strangers’ Wishes", #selector(toggleStrangers), key: "", on: BigFire.shared.isOn)
        item.submenu = sm
        menu.addItem(item)
    }
    @objc private func openFirePage() { NSWorkspace.shared.open(SecretSanta.base.appendingPathComponent("fire")) }
    @objc private func toggleStrangers() { BigFire.shared.turn(on: !BigFire.shared.isOn) }

    @objc private func openConnectPage() { NSWorkspace.shared.open(SecretSanta.base.appendingPathComponent("connect")) }
    @objc private func openMissionPage() { NSWorkspace.shared.open(SecretSanta.base.appendingPathComponent("mission")) }
    @objc private func syncNow() { SecretSanta.shared.sync(force: true) }
    @objc private func toggleGiftReady(_ item: NSMenuItem) {
        guard let v = item.representedObject as? [String], v.count == 2, let loop = Int(v[1]) else { return }
        SecretSanta.shared.setGiftReady(circle: v[0], loop: loop, ready: item.state != .on)
    }
    @objc private func writeFromMenu(_ item: NSMenuItem) {
        guard let v = item.representedObject as? [String], v.count == 2, let loop = Int(v[1]),
              let (c, m) = SecretSanta.shared.last?.mission(circle: v[0], loop: loop) else { return }
        NSApp.activate(ignoringOtherApps: true)            // so the typing lands in the letter
        MissionCard.showWriter(circle: c, mission: m, near: tree.panel.frame, level: level(+2))
    }
    @objc private func openNoteFromMenu(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        openNote(id: id, near: tree.panel.frame)
    }
    @objc private func unmuteFromMenu(_ item: NSMenuItem) {
        guard let v = item.representedObject as? [String], v.count == 2, let loop = Int(v[1]) else { return }
        Task { @MainActor in
            do { try await SecretSanta.shared.muteNotes(circle: v[0], loop: loop, muted: false) }
            catch let e as SantaError { self.alert("Couldn’t turn notes back on", e.message) }
            catch {}
        }
    }
    @objc private func openRevealFromMenu(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        // a gold gift still under the tree is unwrapped, as if clicked: confetti, and notes sign with the name from now on
        if let g = SecretSanta.shared.last?.reveal(circle: id)?.wrappedReveal(in: store.gifts), tree.open(gift: g.id) { return }
        openReveal(circle: id, near: tree.panel.frame)
    }
    @objc private func openMissionFromMenu(_ item: NSMenuItem) {
        guard let v = item.representedObject as? [String], v.count == 2, let loop = Int(v[1]) else { return }
        openMission(circle: v[0], loop: loop, near: tree.panel.frame)
    }
    @objc private func enterCode() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Enter your connect code"
        a.informativeText = "On the website, sign in and click Connect my Mac. Type the 8-letter code it shows (it works for 10 minutes)."
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "ABCD-EFGH"
        field.font = NSFont.monospacedSystemFont(ofSize: 15, weight: .medium)
        a.accessoryView = field
        a.addButton(withTitle: "Connect")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let code = field.stringValue.uppercased().filter { $0.isLetter || $0.isNumber }
        guard code.count == 8 else { alert("That code doesn’t look right", "Codes have 8 letters and numbers, like ABCD-EFGH."); return }
        connect(code: code)
    }
    @objc private func disconnectMac() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Disconnect this Mac?"
        a.informativeText = "Missions stop arriving here. Your circles and your fireplace stay as they are, and you can connect again any time."
        a.addButton(withTitle: "Disconnect")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { SecretSanta.shared.disconnect() }
    }
    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Snow, snowmen and decorations

    private func setupSnow() {
        let k = UI.k
        snow = SnowController(screen: fire.panel.screen ?? NSScreen.main!, mode: store.snowMode)
        snow.fireCenter = { [unowned self] in
            let f = self.fire.panel.frame
            return P(f.minX + FireGeo.flameRect.midX * k, f.minY + FireGeo.flameRect.midY * k)
        }
        snow.buildZone = { [unowned self] in                // by the fireplace and tree, snow is always buildable
            let a = self.fire.panel.frame, b = self.tree.panel.frame
            return (min(a.minX, b.minX) - 520)...(max(a.maxX, b.maxX) + 320)
        }
        snow.onFirstBall = { [unowned self] rect in
            Toast.show("Nice snowball! Roll another one into it to stack them.", icon: SnowArt.icon("eyes"), near: rect, level: self.level(+2))
        }
        snow.onDress = { [unowned self] id, rect in self.dress(id, near: rect) }
        snow.onMelting = { [unowned self] rect in
            Toast.show("It's melting! Build snowmen away from the fire.", icon: SnowArt.icon("eyes"), near: rect, level: self.level(+2))
        }
        snow.onBuilt = { [unowned self] rect in
            Toast.show("A snowman! Click it to dress it up.", icon: SnowArt.icon("nose"), near: rect, level: self.level(+2))
        }
        var have = store.unlocked
        for d in Decos.earned(minutes: store.warmSeconds / 60) where !have.contains(d.id) { have.append(d.id) }
        store.unlocked = have
        snow.begin(calm: store.calm)
        // first time it snows: say how to play
        if !store.snowHintShown && !snow.isOff {
            after(6) { [weak self] in
                guard let self, !self.store.hidden, !self.snow.isOff, let r = self.snow.yardRect else { return }
                self.store.snowHintShown = true
                Toast.show("It's snowing by the fire! Drag through the snow to roll a snowball.", icon: SnowArt.icon("eyes"), near: r, level: self.level(+2))
            }
        }
    }

    /// The cat is fed up: she runs to the nearest snowman and knocks it over. False if there's none.
    private func catRampage() -> Bool {
        guard !snow.isOff, !store.hidden, !paused,
              let id = snow.nearestSnowman(toScreenX: cat.panel.frame.midX), let spot = snow.standSpot(of: id) else { return false }
        let k = UI.k
        let w = cat.panel.frame.width
        let vf = snow.panel.frame
        let fromLeft = cat.panel.frame.midX < spot.x
        let centerX = fromLeft ? spot.x - spot.r - w * 0.18 : spot.x + spot.r + w * 0.18
        let x = min(max(centerX - w / 2, vf.minX), vf.maxX - w)
        cat.rampage(to: P(x, vf.minY + (2 - CatGeo.feetY) * k)) { [weak self] in
            guard let self, let rect = self.snow.knockOver(id) else { return }
            Toast.show("The cat was fed up and knocked over your snowman! 😾", icon: SnowArt.icon("eyes"), near: rect, level: self.level(+2))
        }
        return true
    }

    private func dress(_ id: UUID, near rect: CGRect) {
        DressPanel.show(near: rect, level: level(+2), unlocked: Set(store.unlocked), minutes: store.warmSeconds / 60,
                        isWorn: { [unowned self] d in self.snow.isWorn(d, on: id) },
                        toggle: { [unowned self] d in self.snow.toggle(d, on: id) })
    }

    /// Every minute Hearth is awake and showing counts; a new decoration every 15 minutes.
    private func startWarmClock() {
        let t = Timer(timeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.warmMinute() }
        }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        warmTimer = t
    }

    private func warmMinute() {
        guard !paused, !store.hidden else { return }
        store.warmSeconds += 60
        var have = store.unlocked
        let fresh = Decos.earned(minutes: store.warmSeconds / 60).filter { !have.contains($0.id) }
        guard let newest = fresh.last else { return }
        have += fresh.map(\.id)
        store.unlocked = have
        guard !snow.isOff else { return }                    // snow is off: keep it quiet, it's saved for later
        let anchor = snow.mainSnowman.flatMap { snow.rectOf($0) } ?? cat.panel.frame
        Toast.show("New for your snowman: \(newest.name)", icon: SnowArt.icon(newest.id), near: anchor, level: level(+2))
    }

    private func rescueOffscreen() {
        snow.fit(to: fire.panel.screen ?? NSScreen.main!)
        if validated(fire.panel.frame.origin, size: fire.panel.frame.size) == nil || validated(tree.panel.frame.origin, size: tree.panel.frame.size) == nil {
            store.clearOrigins()
            placeWindows()
        }
    }

    // MARK: Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let img = NSImage(systemSymbolName: "fireplace.fill", accessibilityDescription: "Hearth")
            ?? NSImage(systemSymbolName: "flame.fill", accessibilityDescription: "Hearth")
        img?.isTemplate = true
        statusItem.button?.image = img
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let waiting = store.gifts.count
        let header = NSMenuItem(title: waiting == 0 ? "No gifts waiting. Close the lid tonight 🌙" : "🎁 \(waiting) gift\(waiting == 1 ? "" : "s") under the tree", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let stats = NSMenuItem(title: "\(store.openedCount) opened · \(store.streak)-day streak · \(Holiday.countdown())", action: nil, keyEquivalent: "")
        stats.isEnabled = false
        menu.addItem(stats)
        menu.addItem(.separator())
        addSecretSantaMenu(menu)
        addBigFireMenu(menu)
        menu.addItem(.separator())
        add(menu, "Send Santa Now", #selector(sendSanta), key: "s")
        add(menu, "Call the Cat", #selector(callCat), key: "c")
        add(menu, "Bring Everything Back Here", #selector(resetPositions), key: "")
        menu.addItem(.separator())
        add(menu, snow.isFalling ? "Stop the Snowfall" : "Let It Snow", #selector(toggleSnowfall), key: "")
        let snowItem = NSMenuItem(title: "Snow", action: nil, keyEquivalent: "")
        let sm = NSMenu()
        add(sm, "Always", #selector(snowAlways), key: "", on: store.snowMode == .always)
        add(sm, "Now and Then (a shower every 20 min)", #selector(snowShowers), key: "", on: store.snowMode == .showers)
        add(sm, "Stopped (keep the snow that's down)", #selector(snowStill), key: "", on: store.snowMode == .still)
        add(sm, "Off (no snow at all)", #selector(snowOff), key: "", on: store.snowMode == .off)
        sm.addItem(.separator())
        if snow.isOff {
            let hint = NSMenuItem(title: "Turn snow on to build snowmen", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            sm.addItem(hint)
        } else {
            let dressItem = NSMenuItem(title: snow.hasSnowman ? "Dress the Snowman…" : "Drag in the snow by the fire to roll a snowball, then roll another into it",
                                       action: snow.hasSnowman ? #selector(dressMain) : nil, keyEquivalent: "")
            dressItem.target = self
            sm.addItem(dressItem)
        }
        let mins = store.warmSeconds / 60
        let nextText = Decos.next(after: mins).map { "Next decoration: \($0.name) in \(max(1, Int((Double($0.minutes) - mins).rounded(.up)))) min" } ?? "Every decoration earned 🎉"
        let nextItem = NSMenuItem(title: nextText, action: nil, keyEquivalent: "")
        nextItem.isEnabled = false
        sm.addItem(nextItem)
        if !snow.isOff {
            sm.addItem(.separator())
            add(sm, "Clear the Snow", #selector(clearSnow), key: "")
            if snow.hasAnything { add(sm, "Melt the Snowmen", #selector(meltSnowmen), key: "") }
        }
        snowItem.submenu = sm
        menu.addItem(snowItem)
        let catItem = NSMenuItem(title: "Cat", action: nil, keyEquivalent: "")
        let cm = NSMenu()
        for c in CatArt.coats {
            let i = NSMenuItem(title: c.name, action: #selector(pickCoat(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = c.id
            i.state = store.catCoat == c.id ? .on : .off
            cm.addItem(i)
        }
        cm.addItem(.separator())
        let mood = NSMenuItem(title: cat.moodText, action: nil, keyEquivalent: "")
        mood.isEnabled = false
        cm.addItem(mood)
        catItem.submenu = cm
        menu.addItem(catItem)
        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        let sz = NSMenu()
        add(sz, "Small", #selector(sizeSmall), key: "", on: store.small)
        add(sz, "Medium", #selector(sizeMedium), key: "", on: !store.small)
        sizeItem.submenu = sz
        menu.addItem(sizeItem)
        menu.addItem(.separator())
        add(menu, "Float Above Apps", #selector(toggleTop), key: "", on: store.onTop)
        add(menu, "Calm Mode (fewer animations)", #selector(toggleCalm), key: "", on: store.calm)
        add(menu, "Launch at Login", #selector(toggleLogin), key: "", on: SMAppService.mainApp.status == .enabled)
        add(menu, store.hidden ? "Show Hearth" : "Hide Hearth", #selector(toggleHidden), key: "h")
        if !store.hidden { add(menu, "Turn Off for Today", #selector(offForToday), key: "") }
        menu.addItem(.separator())
        add(menu, "Quit Hearth", #selector(quit), key: "q")
    }

    private func add(_ m: NSMenu, _ title: String, _ sel: Selector, key: String, on: Bool? = nil) {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        if let on { i.state = on ? .on : .off }
        m.addItem(i)
    }

    @objc private func sendSanta() {
        if store.hidden { toggleHidden() }
        santaVisit(slept: Double.random(in: 3600...(9 * 3600)))
    }
    @objc private func callCat() { cat.goToFire(after: 0) }
    @objc private func resetPositions() {
        store.clearOrigins()
        placeWindows()
    }
    @objc private func toggleTop() { store.onTop.toggle(); applyLevel() }
    @objc private func toggleCalm() {
        store.calm.toggle()
        fire.setCalm(store.calm)
        tree.setCalm(store.calm)
        snow.setCalm(store.calm)
    }
    @objc private func toggleHidden() {
        store.hidden.toggle()
        if store.hidden { panels.forEach { $0.orderOut(nil) }; snow.panel.orderOut(nil); DressPanel.closeAny() } else { showAll(); SecretSanta.shared.sync(force: true) }
        snow.setPaused(paused || store.hidden)
    }
    @objc private func snowAlways() { setSnow(.always) }
    @objc private func snowShowers() { setSnow(.showers) }
    @objc private func snowStill() { setSnow(.still) }
    @objc private func snowOff() { setSnow(.off) }
    /// One click from the main menu: stop the flakes (what's down stays), or bring the last kind of snowfall back.
    @objc private func toggleSnowfall() { setSnow(snow.isFalling ? .still : store.lastSnowFall) }
    private func setSnow(_ m: SnowMode) {
        if m == .always || m == .showers { store.lastSnowFall = m }
        store.snowMode = m
        snow.setMode(m)
        if m != .off && !store.hidden { snow.panel.orderFrontRegardless(); MouseRouter.shared.update() }
    }
    @objc private func clearSnow() { snow.clearGround() }
    @objc private func meltSnowmen() { snow.meltAll() }
    @objc private func dressMain() { if let id = snow.mainSnowman, let r = snow.rectOf(id) { dress(id, near: r) } }
    @objc private func pickCoat(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, id != store.catCoat else { return }
        store.catCoat = id
        CatArt.coat = CatArt.coat(id)
        cat.recolor()
    }
    @objc private func sizeSmall() { setSize(small: true) }
    @objc private func sizeMedium() { setSize(small: false) }

    /// Changing size rebuilds every window, so Hearth quietly restarts itself (the cat walks back in).
    private func setSize(small: Bool) {
        guard small != store.small else { return }
        store.small = small
        UserDefaults.standard.synchronize()
        let url = Bundle.main.bundleURL
        guard url.pathExtension == "app" else {
            let a = NSAlert()
            a.messageText = "Restart Hearth to change its size"
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
            return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert()
            a.messageText = "Couldn't change Launch at Login"
            a.informativeText = "Move Hearth.app to your Applications folder and try again.\n\n\(error.localizedDescription)"
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }

    /// Hide everything until tomorrow morning (6 am).
    @objc private func offForToday() {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date()))!
        let until = cal.date(bySettingHour: 6, minute: 0, second: 0, of: tomorrow)!
        UserDefaults.standard.set(until, forKey: "hiddenUntil")
        if !store.hidden { toggleHidden() }
        scheduleReturn()
    }

    private func scheduleReturn() {
        guard let until = UserDefaults.standard.object(forKey: "hiddenUntil") as? Date else { return }
        if until <= Date() {
            UserDefaults.standard.removeObject(forKey: "hiddenUntil")
            if store.hidden { toggleHidden() }
            return
        }
        let t = Timer(fire: until, interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { (NSApp.delegate as? AppDelegate)?.scheduleReturn() }
        }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
    }
}
