import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = Store.shared
    private var fire: FireplaceController!
    private var tree: TreeController!
    private var cat: CatController!
    private var statusItem: NSStatusItem!
    private var sleepWatcher: SleepWatcher!
    private var observers: [NSObjectProtocol] = []
    private var panels: [PetPanel] { [tree.panel, fire.panel, cat.panel] }

    func applicationDidFinishLaunching(_ note: Notification) {
        Art.scale = max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)

        tree = TreeController()
        fire = FireplaceController()
        cat = CatController()

        placeWindows()
        cat.target = { [unowned self] in self.catTarget() }
        cat.fireCenterX = { [unowned self] in self.fire.panel.frame.minX + FireGeo.o.x + 90 }
        fire.onMoveBegan = { [unowned self] in self.cat.fireStartedMoving() }
        fire.onMoveEnded = { [unowned self] in self.cat.goToFire(after: 0.35) }
        fire.onBlaze = { [unowned self] in self.cat.startle() }
        tree.onOpen = { [unowned self] gift, frame in
            self.store.recordOpen()
            QuoteCard.show(note: Quotes.note(for: gift), gift: gift, near: frame, level: self.level(+2))
        }

        for p in panels { MouseRouter.shared.register(p) }
        applyLevel()
        fire.setCalm(store.calm)
        tree.setCalm(store.calm)
        if !store.hidden { showAll() }
        MouseRouter.shared.start()
        setupStatusItem()
        observeSystem()

        sleepWatcher = SleepWatcher { [weak self] secs in self?.santaVisit(slept: secs) }
        scheduleReturn()

        // Cat strolls in on launch.
        let t = catTarget()
        let vf = (fire.panel.screen ?? NSScreen.main!).visibleFrame
        let onRight = t.x > fire.panel.frame.minX + FireGeo.o.x + 30
        let startX = onRight ? t.x + 190 : t.x - 190
        cat.place(at: P(min(max(startX, vf.minX), vf.maxX - CatGeo.size.width), t.y))
        cat.goToFire(after: 1.0)

        if !store.welcomed {
            store.welcomed = true
            after(4.5) { [weak self] in self?.santaVisit(slept: 0, forceRarity: .rare) }
        }
    }

    // MARK: Layout

    private func placeWindows() {
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let defFire = P(vf.maxX - 560, vf.minY + 6)
        let defTree = P(vf.maxX - 262, vf.minY + 6)
        fire.panel.setFrameOrigin(validated(store.origin("fire"), size: FireGeo.size) ?? defFire)
        tree.panel.setFrameOrigin(validated(store.origin("tree"), size: TreeGeo.size) ?? defTree)
        // prefer the cosy side between the fire and the tree
        let catSaved = validated(store.origin("cat"), size: CatGeo.size)
        let side = catSaved?.x ?? (tree.panel.frame.midX >= fire.panel.frame.midX ? fire.panel.frame.maxX : fire.panel.frame.minX - CatGeo.size.width)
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
        let rightX = f.minX + FireGeo.o.x + 172 - CatGeo.size.width / 2
        let leftX = f.minX + FireGeo.o.x + 8 - CatGeo.size.width / 2
        var right = cat.panel.frame.midX >= f.minX + FireGeo.o.x + 90
        if right && rightX + CatGeo.size.width - 14 > vf.maxX { right = false }
        if !right && leftX + 14 < vf.minX { right = true }
        return P(right ? rightX : leftX, f.minY + FireGeo.o.y + 2 - CatGeo.feetY)
    }

    private func level(_ offset: Int = 0) -> NSWindow.Level {
        let base = store.onTop ? NSWindow.Level.floating.rawValue : Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
        return NSWindow.Level(rawValue: base + offset)
    }

    private func applyLevel() {
        tree.panel.level = level()
        fire.panel.level = level()
        cat.panel.level = level(1)
    }

    private func showAll() {
        tree.panel.orderFrontRegardless()
        fire.panel.orderFrontRegardless()
        cat.panel.orderFrontRegardless()
    }

    // MARK: Santa

    func santaVisit(slept: Double, forceRarity: Rarity? = nil) {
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
            // Gifts come from real people; legendary ones and the welcome gift are Santa's own letters.
            let fromSanta = rarity == .legendary || forceRarity != nil
            gifts.append(Gift(seed: UInt64.random(in: 1...UInt64.max), rarity: rarity, arrived: Date(), slot: slot,
                              sleptSeconds: slept, sender: fromSanta ? nil : GiftPool.next()))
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
                MainActor.assumeIsolated { self?.setPaused(paused) }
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
        for p in panels { if let r = p.contentView?.layer { paused ? L.pause(r) : L.resume(r) } }
    }

    private func rescueOffscreen() {
        if validated(fire.panel.frame.origin, size: FireGeo.size) == nil || validated(tree.panel.frame.origin, size: TreeGeo.size) == nil {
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
        add(menu, "Send Santa Now", #selector(sendSanta), key: "s")
        add(menu, "Call the Cat", #selector(callCat), key: "c")
        add(menu, "Bring Everything Back Here", #selector(resetPositions), key: "")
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
    }
    @objc private func toggleHidden() {
        store.hidden.toggle()
        if store.hidden { panels.forEach { $0.orderOut(nil) } } else { showAll() }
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
