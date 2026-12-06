import AppKit

// Snow by the fire, with a little physics:
//  • flakes fall with gusty wind and turbulence; your cursor blows them around; they melt near the fire
//  • they settle into a snowy ground along the bottom of the screen (steep steps slide, like real snow)
//  • drag on the snow to roll a snowball: it grows as it picks snow up and leaves a bare trail
//  • lift a smaller ball onto a bigger one to stack it; two or three balls make a snowman
//  • click a snowman to dress it with decorations you've earned
//  • build it near the fireplace and it slowly melts into a puddle
//  • it also settles on top of app windows (not full-screen ones); move the window, close it, or brush the
//    cursor through it and the snow tumbles down onto the ground or a window below
// It snows over the whole screen and settles along the bottom edge. One transparent window holds it all;
// flakes never catch clicks. Snow on the ground is for building near the fireplace and tree (always), and
// elsewhere only over bare desktop, so it never steals an app's clicks.
//
// Sizes: the weather is the same at every size (yard, speeds, cursor wind are in points); only the pixels
// get smaller (art pixels are PX × UI.k points), and the fire's warmth shrinks with the fire.

/// Always / Now and Then: it snows. Stopped: no new flakes, but the snow that's down stays to play with.
/// Off: no snow at all (the yard is hidden and saved for later).
enum SnowMode: String { case always, showers, still, off }

/// Saved between launches. Positions are in points from the screen's left edge (same at every size);
/// ball radii are in art pixels (snowmen scale with the size setting, like everything else).
struct YardBall: Codable { var r: Double }
struct YardStack: Codable {
    var id = UUID()
    var x: Double
    var balls: [YardBall]
    var worn: [String] = []
    var melt: Double = 0

    init(x: Double, balls: [YardBall], worn: [String] = [], melt: Double = 0) {
        self.x = x; self.balls = balls; self.worn = worn; self.melt = melt
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        x = try c.decode(Double.self, forKey: .x)
        balls = try c.decode([YardBall].self, forKey: .balls)
        worn = try c.decodeIfPresent([String].self, forKey: .worn) ?? []
        melt = try c.decodeIfPresent(Double.self, forKey: .melt) ?? 0
    }
}
struct Yard: Codable {
    var stacks: [YardStack] = []
    /// nil = first version, which stored x in art pixels at Medium (3 pt each).
    var version: Int? = 2

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        stacks = try c.decodeIfPresent([YardStack].self, forKey: .stacks) ?? []
        version = try c.decodeIfPresent(Int.self, forKey: .version)
        if version == nil { for i in stacks.indices { stacks[i].x *= 3 }; version = 2 }
    }
}

@MainActor
final class SnowController: NSObject {
    let panel: PetPanel
    private let view: SnowView
    /// Flame centre in screen coordinates (where the heat is).
    var fireCenter: () -> CGPoint? = { nil }
    /// Screen x range around the fireplace and tree: snow here is always yours to build with.
    var buildZone: () -> ClosedRange<CGFloat>? = { nil }
    var onFirstBall: ((CGRect) -> Void)?
    var onDress: ((UUID, CGRect) -> Void)?
    var onMelting: ((CGRect) -> Void)?
    var onBuilt: ((CGRect) -> Void)?
    private static let maxStacks = 8

    private var ps: CGFloat { PX * UI.k }                  // points per art pixel
    private let maxH = 9                                    // tallest snow on the ground, art pixels
    private var heights: [CGFloat] = []
    private let groundLayer = CALayer()
    private var groundDirty = true
    private var settling = true
    private var lastGroundDraw: CFTimeInterval = 0

    private struct Flake { var p: CGPoint; var v: CGPoint; var fall: CGFloat; var layer: CALayer; var alive: Bool; var shown = CGPoint(x: -1, y: -1); var alpha: Float = 1 }
    private var flakes: [Flake] = []
    private var calm = false

    private(set) var mode: SnowMode
    private var spawning = false                            // is it snowing right now (Always, or a shower)?
    private var systemPaused = false                        // asleep, locked, hidden
    private var occluded = false                            // covered by a full-screen app
    private let showerEpoch = Date()
    private var showerTimer: Timer?

    private var yard: Yard
    private var stackLayers: [CALayer] = []
    private var rendered: [SnowArt.Rendered] = []
    private var spin: [CGFloat] = []
    private var sweating: [Bool] = []

    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var mouse = CGPoint(x: -9999, y: -9999)
    private var mouseV = CGPoint.zero
    private var meltTimer: Timer?
    private var warned = false
    private var observers: [NSObjectProtocol] = []
    private var monitors: [Any] = []

    // dragging
    private enum Grab { case none, pendingRoll, roll(Int), carry(Int), slide(Int, CGFloat) }
    private var grab = Grab.none
    private var downAt = CGPoint.zero
    private var moved = false
    private var dropping: [Int: (y: CGFloat, v: CGFloat)] = [:]

    // snow on app windows
    struct WindowTop { let id: CGWindowID; let frame: CGRect; let snowy: Bool }   // frame in Cocoa screen coordinates
    /// The windows on screen, front to back. Tests swap in made-up windows.
    var windowTops: () -> [WindowTop] = SnowController.liveWindowTops
    private struct Ledge {
        var x0: CGFloat, top: CGFloat                       // left end and the window's top edge (this window's coordinates)
        var heights: [CGFloat]                              // art pixels of snow per column
        var exposed: [Bool]                                 // columns no other window is in front of
        let layer: CALayer
        var dirty = true
        var settling = false
    }
    private var ledges: [CGWindowID: Ledge] = [:]
    private let ledgeMaxH = 6
    private let ledgeInset: CGFloat = 8                     // windows have rounded top corners
    private var lastScan: CFTimeInterval = 0
    private var lastLedgeDraw: CFTimeInterval = 0
    private var scanTimer: Timer?
    private var mouseOnLedge = false
    /// Snow knocked off a window, tumbling down.
    private struct Clump { var p: CGPoint; var v: CGPoint; var amount: CGFloat; let layer: CALayer; var shown = CGPoint(x: -1, y: -1) }
    private var clumps: [Clump] = []
    private static let maxClumps = 140

    init(screen: NSScreen, mode: SnowMode) {
        let vf = screen.visibleFrame
        let size = vf.size
        panel = PetPanel(size: size, scaled: false)
        view = SnowView(frame: CGRect(origin: .zero, size: size))
        self.mode = mode
        yard = Store.shared.yard
        super.init()
        panel.setFrameOrigin(vf.origin)
        panel.contentView = view
        view.layer = CALayer()
        view.wantsLayer = true
        groundLayer.anchorPoint = .zero
        groundLayer.magnificationFilter = .nearest
        groundLayer.zPosition = 1
        view.layer?.addSublayer(groundLayer)
        view.controller = self
        panel.hitShape = { [weak self] p in self?.hits(p) ?? false }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.occluded = !self.panel.occlusionState.contains(.visible)
                self.updateRunning()
            }
        })
    }

    /// Lay the snow down and start it (after `fireCenter` is set).
    func begin(calm: Bool) {
        self.calm = calm
        resetGround()
        clampStacks()
        rebuildFlakes()
        rebuildStacks()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.meltStep(2) }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        meltTimer = t
        let s = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateShower() }
        }
        s.tolerance = 5
        RunLoop.main.add(s, forMode: .common)
        showerTimer = s
        // while it isn't animating, look at the windows once a second, and only if one of them has snow on it
        let w = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.link == nil, self.mode != .off, !self.systemPaused, self.ledgeSnowy else { return }
                self.scanWindows()
            }
        }
        w.tolerance = 0.3
        RunLoop.main.add(w, forMode: .common)
        scanTimer = w
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.wakeIfNearLedge() }
        }) { monitors.append(m) }
        updateShower()
    }

    // MARK: settings

    var isOff: Bool { mode == .off }

    var isFalling: Bool { mode == .always || mode == .showers }

    /// Always / Now and Then / Stopped / Off. Stopped lets the flakes in the air land and sends no more.
    /// Off hides the whole yard (no flakes, ground or snowmen; catches nothing).
    func setMode(_ m: SnowMode) {
        mode = m
        if m == .off { panel.orderOut(nil); DressPanel.closeAny(); dropLedges(animated: false) }
        updateShower()
    }

    /// Now and Then: a 6-minute shower every 20 minutes (the first one starts right away).
    private func updateShower() {
        let phase = Date().timeIntervalSince(showerEpoch).truncatingRemainder(dividingBy: 20 * 60)
        let want = mode == .always || (mode == .showers && phase < 6 * 60)
        if want != spawning {
            spawning = want
            if want { for i in flakes.indices where !flakes[i].alive { respawn(i, staggered: true) } }
        }
        updateRunning()
    }

    func setCalm(_ on: Bool) {
        calm = on
        rebuildFlakes()
    }

    func setPaused(_ paused: Bool) {
        systemPaused = paused
        updateRunning()
    }

    func clearGround() {
        for i in heights.indices { heights[i] = 0 }
        groundDirty = true
        drawGround(force: true)
        dropLedges(animated: false)
    }

    /// Melt every snowman and snowball (each leaves a puddle).
    func meltAll() {
        for i in yard.stacks.indices.reversed() { puddle(at: stackLayers[i].frame); removeStack(i) }
        save()
    }

    /// Follow the fireplace to its screen, keeping the snow and snowmen that fit.
    func fit(to screen: NSScreen) {
        let vf = screen.visibleFrame
        let f = vf
        guard f != panel.frame else { return }
        panel.setFrame(f, display: false)
        view.frame = CGRect(origin: .zero, size: f.size)
        let cols = Int((vf.width / ps).rounded(.up))
        if cols != heights.count { heights = (0..<cols).map { $0 < heights.count ? heights[$0] : 0 } }
        groundDirty = true
        drawGround(force: true)
        clampStacks()
        layoutStacks()
        for i in flakes.indices where flakes[i].alive { respawn(i, staggered: true) }
        dropLedges(animated: false)
    }

    // MARK: running or resting

    private var flakesFalling: Bool { flakes.contains { $0.alive } }
    private var busy: Bool { if case .none = grab { return !dropping.isEmpty } else { return true } }
    /// Snow tumbling off a window, or a window's snow still sliding into place.
    private var tumbling: Bool { !clumps.isEmpty || ledges.values.contains { $0.settling } }

    private func updateRunning() {
        let visible = mode != .off && !systemPaused && !occluded
        if visible && (spawning || flakesFalling || busy || tumbling) { start() } else if !busy { stop() }
    }

    private func start() {
        guard link == nil else { return }
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 12, preferred: 12)   // pixel snow: 12 fps is plenty (measured: ~2–5% WindowServer)
        l.add(to: .main, forMode: .common)
        link = l
        lastTick = CACurrentMediaTime()
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    // MARK: ground

    private func resetGround() {
        let cols = Int((panel.frame.width / ps).rounded(.up))
        let zone = localYard()
        heights = (0..<cols).map { i in
            let x = (CGFloat(i) + 0.5) * ps
            guard zone?.contains(x) == true else { return 0 }
            return 2.6 + 0.8 * sin(CGFloat(i) * 0.07) + 0.5 * sin(CGFloat(i) * 0.23 + 1)
        }
        groundDirty = true
        drawGround(force: true)
    }

    /// Where snow falls and settles: the whole width of the screen.
    private func localYard() -> ClosedRange<CGFloat>? { 0...panel.frame.width }

    private func col(_ x: CGFloat) -> Int { max(0, min(heights.count - 1, Int(x / ps))) }
    private func groundTop(_ x: CGFloat) -> CGFloat { heights.isEmpty ? 0 : heights[col(x)] * ps }
    /// The deepest snow within a finger's width of x (art pixels): grabbing snow shouldn't need pixel aim.
    private func snowNear(_ x: CGFloat) -> CGFloat {
        guard !heights.isEmpty else { return 0 }
        let c = col(x), reach = max(2, Int(10 / ps))
        return heights[max(0, c - reach)...min(heights.count - 1, c + reach)].max() ?? 0
    }

    private func drawGround(force: Bool = false) {
        let now = CACurrentMediaTime()
        guard groundDirty, force || now - lastGroundDraw > 0.2 else { return }
        groundDirty = false
        lastGroundDraw = now
        L.noActions {
            groundLayer.contents = SnowArt.ground(heights, maxH: maxH)
            groundLayer.frame = CGRect(x: 0, y: 0, width: CGFloat(heights.count) * ps, height: CGFloat(maxH) * ps)
        }
    }

    // MARK: flakes

    private func rebuildFlakes() {
        flakes.forEach { $0.layer.removeFromSuperlayer() }
        flakes = []
        let n = calm ? 32 : 64                              // spread over the whole screen
        for i in 0..<n {
            let l = CALayer()
            let big = i % 6 == 0
            l.bounds = CGRect(x: 0, y: 0, width: (big ? 2 : 1) * ps, height: (big ? 2 : 1) * ps)
            l.backgroundColor = NSColor(white: 1, alpha: big ? 0.95 : 0.85).cgColor
            l.zPosition = 3
            l.isHidden = true
            view.layer?.addSublayer(l)
            flakes.append(Flake(p: .zero, v: .zero, fall: CGFloat.random(in: 34...70), layer: l, alive: false))
            if spawning { respawn(i, staggered: false) }
        }
    }

    /// Put a flake back at the top of the yard, or retire it if it isn't snowing.
    private func respawn(_ i: Int, staggered: Bool) {
        guard spawning, let zone = localYard() else {
            flakes[i].alive = false
            flakes[i].layer.isHidden = true
            return
        }
        let top = panel.frame.height + 6
        flakes[i].p = P(CGFloat.random(in: zone), staggered ? top + CGFloat.random(in: 0...400) : CGFloat.random(in: 0...top))
        flakes[i].v = P(0, -flakes[i].fall)
        flakes[i].alive = true
        flakes[i].layer.isHidden = false
    }

    // MARK: loop

    @objc private func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = CGFloat(min(0.1, now - lastTick))
        lastTick = now
        guard dt > 0 else { return }
        step(dt, now: now)
    }

    private func step(_ dt: CGFloat, now: CFTimeInterval) {
        // your cursor, as wind
        let m = NSEvent.mouseLocation
        let local = P(m.x - panel.frame.minX, m.y - panel.frame.minY)
        if mouse.x > -9000 {
            let v = P((local.x - mouse.x) / dt, (local.y - mouse.y) / dt)
            mouseV = P(mouseV.x * 0.5 + max(-2500, min(2500, v.x)) * 0.5, mouseV.y * 0.5 + max(-2500, min(2500, v.y)) * 0.5)
        }
        mouse = local

        // where the windows are (twice a second while it snows or while a window has snow)
        if (spawning || ledgeSnowy) && now - lastScan > 0.5 { scanWindows() }

        let t = CGFloat(now)
        let gust = 14 * sin(t * 0.21) + 9 * sin(t * 0.53 + 2)
        let relax = 1 - exp(-dt * 1.3)
        let reach: CGFloat = 90
        let heat = fireCenter().map { P($0.x - panel.frame.minX, $0.y - panel.frame.minY) }
        let heatR = 150 * UI.k                              // the fire's warmth shrinks with the fire
        let zone = localYard()
        let fadeTop: CGFloat = 70

        L.noActions {
            for i in flakes.indices where flakes[i].alive {
                var f = flakes[i]
                let fromY = f.p.y
                f.v.x += (gust + sin(t * 1.1 + CGFloat(i) * 1.9) * 9 - f.v.x) * relax
                f.v.y += (-f.fall - f.v.y) * relax
                let d = hypot(f.p.x - mouse.x, f.p.y - mouse.y)
                if d < reach {
                    let k = 1 - d / reach, kk = k * k
                    let ux = (f.p.x - mouse.x) / (d + 0.01), uy = (f.p.y - mouse.y) / (d + 0.01)
                    f.v.x += (mouseV.x * 0.5 - f.v.x) * kk * 0.35 + ux * 60 * kk
                    f.v.y += (mouseV.y * 0.5 - f.v.y) * kk * 0.35 + uy * 60 * kk
                }
                f.p.x += f.v.x * dt
                f.p.y += f.v.y * dt
                if let zone {
                    let span = zone.upperBound - zone.lowerBound
                    if f.p.x < zone.lowerBound { f.p.x += span }
                    if f.p.x > zone.upperBound { f.p.x -= span }
                }
                flakes[i] = f
                if let h = heat, hypot(f.p.x - h.x, f.p.y - h.y) < heatR { respawn(i, staggered: true); continue }   // melts in the warmth
                // landed on a window?
                if !ledges.isEmpty, let (id, c) = ledgeLanding(x: f.p.x, from: fromY, to: f.p.y) {
                    // a soft little pile (more than on the ground, so a window shows a dusting within a minute or so)
                    add(i % 6 == 0 ? 1.6 : 1.1, toLedge: id, at: c)
                    respawn(i, staggered: false)
                    if flakes[i].alive { flakes[i].p.y = panel.frame.height + 6 }
                    continue
                }
                if f.p.y <= groundTop(f.p.x) {
                    let c = col(f.p.x)
                    if heights[c] < CGFloat(maxH) - 1 && zone?.contains(f.p.x) == true {
                        heights[c] += i % 6 == 0 ? 0.24 : 0.12; groundDirty = true; settling = true
                    }
                    respawn(i, staggered: false)
                    if flakes[i].alive { flakes[i].p.y = panel.frame.height + 6 }
                    continue
                }
                if f.p.y > panel.frame.height + 300 { flakes[i].p.y = panel.frame.height + 6 }
                // only touch the layer when the flake crosses a pixel (fewer Core Animation commits)
                let snapped = P((flakes[i].p.x / ps).rounded() * ps, (flakes[i].p.y / ps).rounded() * ps)
                if snapped != flakes[i].shown { flakes[i].shown = snapped; f.layer.position = snapped }
                let a = Float(min(1, max(0, (panel.frame.height - flakes[i].p.y) / fadeTop)))   // drift in from nowhere
                if a != flakes[i].alpha { flakes[i].alpha = a; f.layer.opacity = a }
            }
            brushLedges()
            stepLedges()
            stepClumps(dt)
        }
        drawLedges()

        // the ground: steep steps slide down to their neighbours (only after snow lands or is rolled),
        // and it melts near the fire
        var changed = false
        if settling {
            settling = false
            for x in 0..<(heights.count - 1) {
                let d = heights[x] - heights[x + 1]
                if d > 1.6 { heights[x] -= 0.3; heights[x + 1] += 0.3; changed = true }
                else if d < -1.6 { heights[x] += 0.3; heights[x + 1] -= 0.3; changed = true }
            }
            if changed { settling = true }
        }
        if let h = heat, h.x > -heatR * 2, h.x < panel.frame.width + heatR * 2 {
            let span = Int((heatR * 1.4 / ps).rounded())
            let c0 = col(h.x)
            for c in max(0, c0 - span)...min(heights.count - 1, c0 + span) where heights[c] > 0.01 {
                let x = (CGFloat(c) + 0.5) * ps
                if hypot(x - h.x, h.y) < heatR { heights[c] = max(0, heights[c] - dt * 0.6); changed = true }   // about the fireplace's width
            }
        }
        if changed { groundDirty = true }
        drawGround()

        // a dropped ball falls back to the ground
        if !dropping.isEmpty {
            for (i, d) in dropping {
                guard i < yard.stacks.count else { dropping[i] = nil; continue }
                var y = d.y + d.v * dt, v = d.v - 1800 * dt
                let floor = groundTop(CGFloat(yard.stacks[i].x))
                if y <= floor { y = floor; v = 0; dropping[i] = nil } else { dropping[i] = (y, v) }
                placeStack(i, y: dropping[i] == nil ? nil : y)
            }
        }

        // nothing left to animate: rest (no wakeups until it snows again or you play)
        if !spawning && !flakesFalling && !busy && !settling && !tumbling && !mouseOnLedge { stop() }
    }

    // MARK: snow on app windows

    /// Every window on screen, front to back, in Cocoa screen coordinates. Only plain app windows of a decent
    /// size catch snow; everything (menus, the Dock, panels) still counts for what's in front of what.
    static func liveWindowTops() -> [WindowTop] {
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let me = getpid()
        let full = primary.frame.size
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != me,
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1
            // see-through overlays that cover a whole display (other than app windows) don't hide anything
            if layer != 0 && r.width >= full.width && r.height >= full.height - 40 { return nil }
            let frame = CGRect(x: r.minX, y: primary.frame.height - r.maxY, width: r.width, height: r.height)
            return WindowTop(id: id, frame: frame, snowy: layer == 0 && alpha > 0.3 && r.width >= 160 && r.height >= 100)
        }
    }

    private var ledgeSnowy: Bool { ledges.values.contains { $0.heights.contains { $0 > 0.2 } } }

    /// Look at the windows: new ones get a snowy ledge; moved, resized from the left, minimised or closed
    /// ones drop their snow.
    private func scanWindows() {
        lastScan = CACurrentMediaTime()
        let origin = panel.frame.origin, W = panel.frame.width, H = panel.frame.height
        var front: [CGRect] = []
        var seen = Set<CGWindowID>()
        for w in windowTops() {
            let f = w.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            defer { front.append(f) }
            let maximised = f.width >= W - 8 && f.height >= H - 40
            guard w.snowy, !maximised, f.maxY > 60, f.maxY < H - CGFloat(ledgeMaxH) * ps, f.maxX > 0, f.minX < W else { continue }
            seen.insert(w.id)
            let x0 = f.minX + ledgeInset
            let n = max(1, Int((f.width - 2 * ledgeInset) / ps))
            var l = ledges[w.id] ?? newLedge(x0: x0, top: f.maxY, n: n)
            if abs(l.x0 - x0) > 0.5 || abs(l.top - f.maxY) > 0.5 {
                shakeOff(&l)
                l.x0 = x0
                l.top = f.maxY
            }
            if l.heights.count != n { resize(&l, to: n) }
            let exposed = (0..<n).map { c -> Bool in
                let x = x0 + (CGFloat(c) + 0.5) * ps
                return x > 0 && x < W && !front.contains { $0.contains(P(x, f.maxY + 1)) }
            }
            if exposed != l.exposed { l.exposed = exposed; l.dirty = true }
            ledges[w.id] = l
        }
        // gone (closed, minimised, hidden, or you switched Spaces): its snow goes with it, quietly. Snow tumbling
        // out of thin air on the new Space would look like a glitch.
        for id in Array(ledges.keys) where !seen.contains(id) {
            ledges[id]!.layer.removeFromSuperlayer()
            ledges[id] = nil
        }
        drawLedges(force: true)
        if !clumps.isEmpty { updateRunning() }
    }

    private func newLedge(x0: CGFloat, top: CGFloat, n: Int) -> Ledge {
        let layer = CALayer()
        layer.anchorPoint = .zero
        layer.magnificationFilter = .nearest
        layer.zPosition = 1
        layer.isHidden = true
        view.layer?.addSublayer(layer)
        return Ledge(x0: x0, top: top, heights: Array(repeating: 0, count: n), exposed: Array(repeating: true, count: n), layer: layer)
    }

    /// The window got narrower or wider: snow past the new end falls off.
    private func resize(_ l: inout Ledge, to n: Int) {
        if n < l.heights.count {
            for c in n..<l.heights.count where l.heights[c] > 0.3 {
                clump(at: P(l.x0 + (CGFloat(c) + 0.5) * ps, l.top + ps), v: P(.random(in: -30...30), .random(in: 0...40)), amount: l.heights[c])
            }
            l.heights = Array(l.heights.prefix(n))
            l.exposed = Array(l.exposed.prefix(n))
        } else {
            l.heights += Array(repeating: 0, count: n - l.heights.count)
            l.exposed += Array(repeating: true, count: n - l.exposed.count)
        }
        l.dirty = true
    }

    /// All of a window's snow tumbles off (it moved, or went away), in clumps of a few columns.
    private func shakeOff(_ l: inout Ledge) {
        var c = 0
        while c < l.heights.count {
            let group = c..<min(l.heights.count, c + 4)
            let amount = group.reduce(CGFloat(0)) { $0 + (l.exposed[$1] ? l.heights[$1] : 0) }
            if amount > 0.4 {
                let x = l.x0 + (CGFloat(group.lowerBound) + 2) * ps
                clump(at: P(x, l.top + ps), v: P(.random(in: -35...35), .random(in: 10...80)), amount: amount)
            }
            c += 4
        }
        for i in l.heights.indices { l.heights[i] = 0 }
        l.dirty = true
        l.settling = false
    }

    /// The highest window surface a falling thing crosses between two heights at x: (window, column).
    private func ledgeLanding(x: CGFloat, from: CGFloat, to: CGFloat) -> (CGWindowID, Int)? {
        var best: (CGWindowID, Int, CGFloat)?
        for (id, l) in ledges {
            let c = Int(floor((x - l.x0) / ps))
            guard c >= 0, c < l.heights.count, l.exposed[c] else { continue }
            let surface = l.top + l.heights[c] * ps
            if from >= surface && to <= surface && surface > (best?.2 ?? -1) { best = (id, c, surface) }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// Snow on a window piles up like the ground, except the ends: there it tumbles off the edge.
    private func stepLedges() {
        for id in Array(ledges.keys) {
            guard var l = ledges[id], l.settling else { continue }
            l.settling = false
            let n = l.heights.count
            for x in 0..<max(0, n - 1) {
                let d = l.heights[x] - l.heights[x + 1]
                if d > 1.4 { l.heights[x] -= 0.25; l.heights[x + 1] += 0.25; l.settling = true }
                else if d < -1.4 { l.heights[x] += 0.25; l.heights[x + 1] -= 0.25; l.settling = true }
            }
            for (c, dir) in [(0, CGFloat(-1)), (n - 1, CGFloat(1))] where l.heights[c] > 1.5 {
                l.heights[c] -= 0.4
                let x = l.x0 + (c == 0 ? -ps : CGFloat(n) * ps + ps)
                clump(at: P(x, l.top + ps), v: P(dir * .random(in: 10...40), 0), amount: 0.4)
                l.settling = true
            }
            l.dirty = true
            ledges[id] = l
        }
    }

    /// Sweep the cursor through a window's snow and it flies off the way you pushed it.
    private func brushLedges() {
        mouseOnLedge = false
        guard !ledges.isEmpty else { return }
        let fast = hypot(mouseV.x, mouseV.y) > 120
        for id in Array(ledges.keys) {
            guard var l = ledges[id] else { continue }
            let n = l.heights.count
            guard mouse.x >= l.x0 - 12, mouse.x <= l.x0 + CGFloat(n) * ps + 12,
                  mouse.y >= l.top - 10, mouse.y <= l.top + CGFloat(ledgeMaxH) * ps + 18,
                  l.heights.contains(where: { $0 > 0.2 }) else { continue }
            mouseOnLedge = true
            guard fast else { continue }
            let c0 = Int(floor((mouse.x - l.x0) / ps)), span = Int(16 / ps) + 1
            let lo = max(0, c0 - span), hi = min(n - 1, c0 + span)
            guard lo <= hi else { continue }
            var took = false
            var c = lo
            while c <= hi {
                let group = c...min(hi, c + 2)
                let amount = group.reduce(CGFloat(0)) { $0 + (l.exposed[$1] ? l.heights[$1] : 0) }
                if amount > 0.3 {
                    let x = l.x0 + (CGFloat(group.lowerBound) + 1.5) * ps
                    clump(at: P(x, l.top + ps * 1.5), v: P(mouseV.x * 0.35 + .random(in: -30...30), max(30, mouseV.y * 0.35) + .random(in: 0...70)), amount: amount)
                    for k in group { l.heights[k] = 0 }
                    took = true
                }
                c += 3
            }
            if took { l.dirty = true; l.settling = true; ledges[id] = l }
        }
    }

    /// While nothing is animating, a cursor coming near a snowy window wakes the snow up so it can be brushed off.
    private func wakeIfNearLedge() {
        guard link == nil, mode != .off, !systemPaused, !occluded, !ledges.isEmpty else { return }
        let m = NSEvent.mouseLocation
        let p = P(m.x - panel.frame.minX, m.y - panel.frame.minY)
        for l in ledges.values where p.x >= l.x0 - 12 && p.x <= l.x0 + CGFloat(l.heights.count) * ps + 12
            && p.y >= l.top - 10 && p.y <= l.top + CGFloat(ledgeMaxH) * ps + 18 && l.heights.contains(where: { $0 > 0.2 }) {
            mouse = p
            start()
            return
        }
    }

    private func clump(at p: CGPoint, v: CGPoint, amount: CGFloat) {
        guard clumps.count < SnowController.maxClumps else {           // too many at once: the rest lands straight away
            if let (id, c) = ledgeLanding(x: p.x, from: p.y, to: -1) { add(amount, toLedge: id, at: c) } else { addToGround(amount, at: p.x) }
            return
        }
        let l = CALayer()
        let big = amount > 3
        l.bounds = CGRect(x: 0, y: 0, width: (big ? 3 : 2) * ps, height: (big ? 2 : 2) * ps)
        l.backgroundColor = NSColor(white: 1, alpha: 0.97).cgColor
        l.zPosition = 3
        l.position = p
        view.layer?.addSublayer(l)
        clumps.append(Clump(p: p, v: v, amount: amount, layer: l))
    }

    /// Clumps fall with gravity and land on a window below, or on the ground.
    private func stepClumps(_ dt: CGFloat) {
        guard !clumps.isEmpty else { return }
        for k in clumps.indices.reversed() {
            var c = clumps[k]
            let fromY = c.p.y
            c.v.y -= 900 * dt
            c.v.x *= 1 - min(1, dt * 1.5)
            c.p.x += c.v.x * dt
            c.p.y += c.v.y * dt
            if c.v.y < 0, let (id, col) = ledgeLanding(x: c.p.x, from: fromY, to: c.p.y) {
                add(c.amount, toLedge: id, at: col)
                c.layer.removeFromSuperlayer(); clumps.remove(at: k); continue
            }
            if c.p.y <= groundTop(c.p.x) || c.p.x < -40 || c.p.x > panel.frame.width + 40 {
                if c.p.x >= 0 && c.p.x <= panel.frame.width { addToGround(c.amount, at: c.p.x) }
                c.layer.removeFromSuperlayer(); clumps.remove(at: k); continue
            }
            let snapped = P((c.p.x / ps).rounded() * ps, (c.p.y / ps).rounded() * ps)
            if snapped != c.shown { c.shown = snapped; c.layer.position = snapped }
            clumps[k] = c
        }
    }

    /// A little pile, spread over a few columns (`amount` is the total, in art-pixel columns of snow).
    private static let spread: [(Int, CGFloat)] = [(-2, 0.1), (-1, 0.2), (0, 0.4), (1, 0.2), (2, 0.1)]

    private func add(_ amount: CGFloat, toLedge id: CGWindowID, at c: Int) {
        guard var l = ledges[id] else { return }
        for (dk, share) in SnowController.spread where c + dk >= 0 && c + dk < l.heights.count {
            l.heights[c + dk] = min(CGFloat(ledgeMaxH) - 1, l.heights[c + dk] + amount * share)
        }
        l.dirty = true
        l.settling = true
        ledges[id] = l
    }

    private func addToGround(_ amount: CGFloat, at x: CGFloat) {
        guard !heights.isEmpty else { return }
        let c = col(x)
        for (dk, share) in SnowController.spread where c + dk >= 0 && c + dk < heights.count {
            heights[c + dk] = min(CGFloat(maxH) - 1, heights[c + dk] + amount * share)
        }
        groundDirty = true
        settling = true
    }

    /// Forget every window's snow (snow turned off, cleared, or moved to another display).
    private func dropLedges(animated: Bool) {
        for id in Array(ledges.keys) {
            var l = ledges[id]!
            if animated { shakeOff(&l) }
            l.layer.removeFromSuperlayer()
        }
        ledges = [:]
        if !animated { clumps.forEach { $0.layer.removeFromSuperlayer() }; clumps = [] }
    }

    private func drawLedges(force: Bool = false) {
        let now = CACurrentMediaTime()
        guard force || now - lastLedgeDraw > 0.2 else { return }
        lastLedgeDraw = now
        L.noActions {
            for id in Array(ledges.keys) {
                guard var l = ledges[id], l.dirty else { continue }
                l.dirty = false
                let shown = l.heights.indices.map { l.exposed[$0] ? l.heights[$0] : 0 }
                let any = shown.contains { $0 >= 0.5 }
                l.layer.isHidden = !any
                if any {
                    l.layer.contents = SnowArt.ground(shown, maxH: ledgeMaxH)
                    l.layer.frame = CGRect(x: l.x0, y: l.top, width: CGFloat(shown.count) * ps, height: CGFloat(ledgeMaxH) * ps)
                }
                ledges[id] = l
            }
        }
    }

    // Test hooks (Hearth --snowtest)
    func testStep(_ dt: CGFloat) { step(dt, now: CACurrentMediaTime()) }
    func testScan() { scanWindows() }
    var testLedgeSnow: CGFloat { ledges.values.reduce(0) { $0 + $1.heights.reduce(0, +) } }
    var testClumps: Int { clumps.count }
    var testGroundSnow: CGFloat { heights.reduce(0, +) }
    var testFlakesAlive: Int { flakes.filter(\.alive).count }
    var testLedgeCount: Int { ledges.count }
    func testLedgeSnow(of id: CGWindowID) -> CGFloat { ledges[id]?.heights.reduce(0, +) ?? 0 }

    // MARK: snowballs + snowmen

    private func rebuildStacks() {
        stackLayers.forEach { $0.removeFromSuperlayer() }
        stackLayers = []
        rendered = []
        spin = []
        sweating = []
        for _ in yard.stacks { addStackLayer() }
        for i in yard.stacks.indices { render(i) }
        layoutStacks()
    }

    /// Keep every snowman on this screen (e.g. after a smaller display or a resolution change).
    private func clampStacks() {
        for i in yard.stacks.indices {
            let r = CGFloat(yard.stacks[i].balls.map(\.r).max() ?? 3) * ps
            yard.stacks[i].x = Double(max(r, min(panel.frame.width - r, CGFloat(yard.stacks[i].x))))
        }
    }

    private func addStackLayer() {
        let l = CALayer()
        l.anchorPoint = .zero
        l.magnificationFilter = .nearest
        l.zPosition = 2
        view.layer?.addSublayer(l)
        stackLayers.append(l)
        spin.append(CGFloat.random(in: 0...6))
        sweating.append(false)
        rendered.append(SnowArt.stack(YardStack(x: 0, balls: [YardBall(r: 2)]), spin: 0, sweating: false))
    }

    private func render(_ i: Int) {
        guard i < yard.stacks.count else { return }
        rendered[i] = SnowArt.stack(yard.stacks[i], spin: spin[i], sweating: sweating[i])
        L.noActions { stackLayers[i].contents = rendered[i].image }
    }

    private func layoutStacks() { for i in yard.stacks.indices { placeStack(i, y: nil) } }

    /// Position a stack: on the ground, or at `y` (carried / falling).
    private func placeStack(_ i: Int, y: CGFloat?) {
        let r = rendered[i]
        let x = CGFloat(yard.stacks[i].x)
        let bottom = y ?? groundTop(x)
        L.noActions {
            stackLayers[i].frame = CGRect(x: x - (CGFloat(r.centerX) + 0.5) * ps, y: bottom - CGFloat(r.base) * ps,
                                          width: CGFloat(r.canvas.w) * ps, height: CGFloat(r.canvas.h) * ps)
        }
    }

    private func save() { Store.shared.yard = yard }

    private func removeStack(_ i: Int) {
        stackLayers[i].removeFromSuperlayer()
        stackLayers.remove(at: i)
        rendered.remove(at: i)
        spin.remove(at: i)
        sweating.remove(at: i)
        yard.stacks.remove(at: i)
        dropping = [:]
    }

    private func index(of id: UUID) -> Int? { yard.stacks.firstIndex { $0.id == id } }

    /// Put loose stack `i` onto stack `j` (up to 3 balls, biggest at the bottom). Returns the new index of `j`.
    @discardableResult
    private func merge(_ i: Int, into j: Int) -> Int {
        let wasSnowman = yard.stacks[j].balls.count >= 2
        yard.stacks[j].balls = (yard.stacks[j].balls + yard.stacks[i].balls).sorted { $0.r > $1.r }
        yard.stacks[j].worn = Array(Set(yard.stacks[j].worn + yard.stacks[i].worn))
        yard.stacks[j].melt = min(yard.stacks[j].melt, yard.stacks[i].melt)
        removeStack(i)
        let target = j > i ? j - 1 : j
        if yard.stacks[target].worn.isEmpty { yard.stacks[target].worn = Store.shared.unlocked.filter { ["eyes", "nose"].contains($0) } }
        render(target)
        placeStack(target, y: nil)
        if !wasSnowman { onBuilt?(screenRect(target)) }
        return target
    }

    /// A stack that a ball at x (radius r, art px) is touching, with room on top.
    private func stackTouching(_ i: Int, x: CGFloat, r: CGFloat, slack: CGFloat) -> Int? {
        let total = yard.stacks[i].balls.count
        return yard.stacks.indices.first { j in
            guard j != i, yard.stacks[j].balls.count + total <= 3 else { return false }
            let rj = CGFloat(yard.stacks[j].balls.map(\.r).max() ?? 3)
            return abs(CGFloat(yard.stacks[j].x) - x) < (rj + r) * ps * slack
        }
    }

    /// Which stack (and which ball in it, bottom = 0) is under this point?
    private func stackAt(_ p: CGPoint) -> (Int, Int)? {
        for i in yard.stacks.indices.reversed() {
            let f = stackLayers[i].frame
            guard f.contains(p) else { continue }
            let c = rendered[i].canvas
            let px = Int((p.x - f.minX) / ps), py = Int((p.y - f.minY) / ps)
            guard c[px, py] >> 24 > 40 else { continue }
            let s = yard.stacks[i]
            var top = CGFloat(rendered[i].base)
            for (b, ball) in s.balls.enumerated() {
                top += CGFloat(ball.r) * 2 * (1 - 0.55 * CGFloat(s.melt)) * 0.86
                if CGFloat(py) <= top || b == s.balls.count - 1 { return (i, b) }
            }
        }
        return nil
    }

    private func hits(_ p: CGPoint) -> Bool {
        guard mode != .off else { return false }
        if stackAt(p) != nil { return true }
        // a generous strip over the snow (it's only a few pixels tall), so the first try catches it
        let near = snowNear(p.x)
        guard near >= 0.8, p.y <= near * ps + 16 else { return false }
        if let z = buildZone(), z.contains(p.x + panel.frame.minX) { return true }   // by the fire: always buildable
        return desktopUnder(p)
    }

    /// Is there bare desktop under this point (no app window)? Snow lying over an app never takes its clicks.
    private var desktopCache: (n: Int, desktop: Bool) = (-1, true)
    private func desktopUnder(_ p: CGPoint) -> Bool {
        let sp = P(p.x + panel.frame.minX, p.y + panel.frame.minY)
        let n = NSWindow.windowNumber(at: sp, belowWindowWithWindowNumber: panel.windowNumber)
        if n == desktopCache.n { return desktopCache.desktop }
        var desktop = true
        if n > 0, let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(n)) as? [[String: Any]])?.first {
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            let pid = info[kCGWindowOwnerPID as String] as? Int32 ?? 0
            desktop = layer < 0 || pid == getpid()          // wallpaper / desktop icons, or our own things
        }
        desktopCache = (n, desktop)
        return desktop
    }

    private func screenRect(_ i: Int) -> CGRect { stackLayers[i].frame.offsetBy(dx: panel.frame.minX, dy: panel.frame.minY) }

    // MARK: mouse (called by SnowView)

    func mouseDown(_ p: CGPoint) {
        downAt = p
        moved = false
        panel.isDragging = true
        DressPanel.closeAny()
        if let (i, b) = stackAt(p) {
            let s = yard.stacks[i]
            if s.balls.count == 1 { grab = .roll(i) }
            else if b == s.balls.count - 1 { grab = .carry(i) }     // dragging the head lifts it off
            else { grab = .slide(i, p.x - CGFloat(s.x)) }
        } else {
            grab = snowNear(p.x) >= 0.8 ? .pendingRoll : .none     // a ball starts only once you actually drag
        }
        updateRunning()
    }

    func mouseDragged(_ p0: CGPoint) {
        let p = P(max(0, min(panel.frame.width, p0.x)), max(0, min(panel.frame.height, p0.y)))
        if hypot(p.x - downAt.x, p.y - downAt.y) > 3 { moved = true }
        guard moved else { return }
        switch grab {
        case .none: return
        case .pendingRoll:
            guard yard.stacks.count < SnowController.maxStacks else { grab = .none; return }
            yard.stacks.append(YardStack(x: Double(downAt.x), balls: [YardBall(r: 3.5)]))
            addStackLayer()
            let i = yard.stacks.count - 1
            render(i)
            placeStack(i, y: nil)
            grab = .roll(i)
            mouseDragged(p0)
        case .roll(let i):
            let r = CGFloat(yard.stacks[i].balls[0].r) * ps
            if p.y > groundTop(p.x) + r * 2 + 70 { grab = .carry(i); mouseDragged(p0); return }   // clearly lifted, not a wobbly drag
            roll(i, to: p.x)
        case .carry(var i):
            if yard.stacks[i].balls.count > 1 {                       // take the head off; the body keeps its clothes
                let ball = yard.stacks[i].balls.removeLast()
                render(i)
                placeStack(i, y: nil)
                yard.stacks.append(YardStack(x: Double(p.x), balls: [ball]))
                addStackLayer()
                i = yard.stacks.count - 1
                render(i)
                grab = .carry(i)
            }
            let r = CGFloat(yard.stacks[i].balls[0].r) * ps
            yard.stacks[i].x = Double(max(r, min(panel.frame.width - r, p.x)))
            placeStack(i, y: max(0, min(panel.frame.height - 2 * r, p.y - r)))
        case .slide(let i, let dx):
            let r = CGFloat(yard.stacks[i].balls.map(\.r).max() ?? 3) * ps
            yard.stacks[i].x = Double(max(r, min(panel.frame.width - r, p.x - dx)))
            placeStack(i, y: nil)
        }
    }

    func mouseUp(_ p0: CGPoint) {
        panel.isDragging = false
        defer { grab = .none; save(); MouseRouter.shared.update(); updateRunning() }
        if !moved {
            switch grab {                                        // a click on a snowman opens its wardrobe
            case .slide(let i, _), .carry(let i):
                if yard.stacks[i].balls.count > 1 { onDress?(yard.stacks[i].id, screenRect(i)) }
            default: break
            }
            return
        }
        if case .roll(let i) = grab, yard.stacks.count == 1, yard.stacks[i].balls.count == 1, !Store.shared.stackHintShown {
            Store.shared.stackHintShown = true
            onFirstBall?(screenRect(i))
        }
        guard case .carry(let i) = grab else { return }
        // dropped anywhere above another stack (and there's room): it goes on, biggest ball at the bottom
        let r = CGFloat(yard.stacks[i].balls[0].r)
        if let j = stackTouching(i, x: CGFloat(yard.stacks[i].x), r: r, slack: 1.1) { merge(i, into: j); return }
        dropping[i] = (stackLayers[i].frame.minY + CGFloat(rendered[i].base) * ps, 0)
    }

    /// Roll a ball along the ground: it grows from the snow it picks up and leaves a bare trail.
    private func roll(_ i: Int, to x: CGFloat) {
        var s = yard.stacks[i]
        let from = CGFloat(s.x)
        let target = max(0, min(panel.frame.width, x))
        let steps = max(1, Int(abs(target - from) / ps))
        var area = CGFloat.pi * CGFloat(s.balls[0].r * s.balls[0].r)
        for k in 1...steps {
            let cx = from + (target - from) * CGFloat(k) / CGFloat(steps)
            guard sqrt(area / .pi) < 16 else { continue }
            let c = col(cx)
            let take = min(heights[c], 2)
            if take > 0 { heights[c] -= take; area += take * 1.6; groundDirty = true; settling = true }
        }
        let r = min(16, sqrt(area / .pi))
        spin[i] -= (target - from) / max(1, r * ps)            // speckles roll the way the ball goes
        s.balls[0].r = Double(r)
        s.x = Double(target)
        yard.stacks[i] = s
        render(i)
        placeStack(i, y: nil)
        drawGround()
        // rolled into another ball: it pops on top (biggest at the bottom)
        if let j = stackTouching(i, x: CGFloat(s.x), r: r, slack: 0.85) {
            merge(i, into: j)
            grab = .none
        }
    }

    // MARK: dressing (by id, so a snowman melting meanwhile can't mix things up)

    func isWorn(_ deco: String, on id: UUID) -> Bool { index(of: id).map { yard.stacks[$0].worn.contains(deco) } ?? false }
    func exists(_ id: UUID) -> Bool { index(of: id) != nil }

    func toggle(_ decoId: String, on id: UUID) {
        guard let i = index(of: id), let deco = Decos.byId(decoId) else { return }
        var s = yard.stacks[i]
        if let k = s.worn.firstIndex(of: decoId) {
            s.worn.remove(at: k)
            if decoId == "arms" { s.worn.removeAll { $0 == "mittens" || $0 == "candycane" } }   // nothing to hold them
        } else {
            // one of each piece: take it off any other snowman; one hat / one neck piece at a time
            for j in yard.stacks.indices where j != i && yard.stacks[j].worn.contains(decoId) {
                yard.stacks[j].worn.removeAll { $0 == decoId }
                render(j)
            }
            s.worn.removeAll { Decos.byId($0)?.slot == deco.slot && [.head, .neck].contains(deco.slot) }
            s.worn.append(decoId)
            if (decoId == "mittens" || decoId == "candycane") && !s.worn.contains("arms") && Store.shared.unlocked.contains("arms") {
                s.worn.append("arms")                         // mittens and a candy cane need arms
            }
        }
        yard.stacks[i] = s
        render(i)
        placeStack(i, y: nil)
        save()
    }

    // MARK: melting near the fire (only while you're here to see it)

    private func meltStep(_ dt: Double) {
        guard !yard.stacks.isEmpty, mode != .off, !systemPaused, let h = fireCenter() else { return }
        let heat = P(h.x - panel.frame.minX, h.y - panel.frame.minY)
        let reach = 260 * UI.k
        var removed = false
        for i in yard.stacks.indices.reversed() {
            let x = CGFloat(yard.stacks[i].x)
            let d = hypot(x - heat.x, groundTop(x) - heat.y + 40 * UI.k)
            let hot = d < reach
            if hot {
                yard.stacks[i].melt = min(1, yard.stacks[i].melt + dt * Double(1 / 300 + (1 - d / reach) / 80))   // ~1 min beside the fire, ~5 at the edge
                if !warned { warned = true; onMelting?(screenRect(i)) }
            }
            if hot != sweating[i] || hot { sweating[i] = hot; render(i); placeStack(i, y: nil) }
            if yard.stacks[i].melt >= 1 { puddle(at: stackLayers[i].frame); removeStack(i); removed = true }
        }
        if yard.stacks.allSatisfy({ $0.melt == 0 }) { warned = false }
        if removed || yard.stacks.contains(where: { $0.melt > 0 }) { save() }
    }

    /// A melted snowman leaves a puddle that dries up.
    private func puddle(at f: CGRect) {
        let l = CALayer()
        l.backgroundColor = NSColor(srgbRed: 0.62, green: 0.77, blue: 1, alpha: 0.5).cgColor
        l.frame = CGRect(x: f.midX - f.width * 0.4, y: f.minY, width: f.width * 0.8, height: ps * 2)
        l.zPosition = 2
        view.layer?.addSublayer(l)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 8
        fade.fillMode = .forwards
        fade.isRemovedOnCompletion = false
        l.add(fade, forKey: "dry")
        after(8.2) { l.removeFromSuperlayer() }
    }

    // MARK: the cat's revenge

    /// The snowman closest to a screen x (the grumpy cat goes for this one).
    func nearestSnowman(toScreenX sx: CGFloat) -> UUID? {
        yard.stacks.filter { $0.balls.count >= 2 }.min { abs(CGFloat($0.x) + panel.frame.minX - sx) < abs(CGFloat($1.x) + panel.frame.minX - sx) }?.id
    }

    /// Where a snowman stands: screen x of its centre and its base radius in points.
    func standSpot(of id: UUID) -> (x: CGFloat, r: CGFloat)? {
        guard let i = index(of: id) else { return nil }
        return (CGFloat(yard.stacks[i].x) + panel.frame.minX, CGFloat(yard.stacks[i].balls.map(\.r).max() ?? 3) * ps)
    }

    /// Knocked over: the balls tumble apart (a bit smaller), its clothes go back to the wardrobe, snow flies.
    @discardableResult
    func knockOver(_ id: UUID) -> CGRect? {
        guard let i = index(of: id), yard.stacks[i].balls.count >= 2 else { return nil }
        let rect = screenRect(i)
        let s = yard.stacks[i]
        let x = CGFloat(s.x)
        let base = CGFloat(s.balls[0].r) * ps
        burstSnow(at: P(x, stackLayers[i].frame.midY), width: stackLayers[i].frame.width)
        removeStack(i)
        var side: CGFloat = 1
        for (k, b) in s.balls.enumerated() {
            let r = max(2.5, b.r * 0.82)
            let off = k == 0 ? 0 : side * (base + CGFloat(r) * ps * (1.2 + CGFloat(k) * 0.9))
            side = -side
            let bx = max(CGFloat(r) * ps, min(panel.frame.width - CGFloat(r) * ps, x + off))
            yard.stacks.append(YardStack(x: Double(bx), balls: [YardBall(r: r)]))
            addStackLayer()
            let j = yard.stacks.count - 1
            render(j)
            placeStack(j, y: nil)
            if k > 0 { dropping[j] = (stackLayers[j].frame.minY + CGFloat(rendered[j].base) * ps + base * CGFloat(k), 0) }
        }
        updateRunning()
        start()
        save()
        return rect
    }

    /// A puff of snow flying off in every direction.
    private func burstSnow(at c: CGPoint, width: CGFloat) {
        for k in 0..<18 {
            let l = CALayer()
            let sz = (k % 4 == 0 ? 2 : 1) * ps
            l.bounds = CGRect(x: 0, y: 0, width: sz, height: sz)
            l.backgroundColor = NSColor(white: 1, alpha: 0.95).cgColor
            l.position = c
            l.zPosition = 4
            view.layer?.addSublayer(l)
            let a = CGFloat(k) / 18 * .pi * 2
            let reach = width * CGFloat.random(in: 0.4...0.9)
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = c
            move.toValue = P(c.x + cos(a) * reach, max(2, c.y + sin(a) * reach * 0.7))
            move.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            let g = CAAnimationGroup()
            g.animations = [move, fade]
            g.duration = 0.9
            g.fillMode = .forwards
            g.isRemovedOnCompletion = false
            l.add(g, forKey: "puff")
            after(1) { l.removeFromSuperlayer() }
        }
    }

    var hasSnowman: Bool { yard.stacks.contains { $0.balls.count >= 2 } }
    var hasAnything: Bool { !yard.stacks.isEmpty }
    /// The snowman to dress from the menu: the tallest one.
    var mainSnowman: UUID? {
        yard.stacks.filter { $0.balls.count >= 2 }.max { $0.balls.count < $1.balls.count }?.id
    }
    func rectOf(_ id: UUID) -> CGRect? { index(of: id).map { screenRect($0) } }
    /// Near the fireplace, on the ground (for the first-time hint).
    var yardRect: CGRect? {
        guard let h = fireCenter() else { return nil }
        return CGRect(x: h.x - 220 * UI.k, y: panel.frame.minY, width: 2, height: 30)
    }
}

/// Mouse for the snow window: rolling, carrying and stacking instead of moving the window.
final class SnowView: NSView {
    weak var controller: SnowController?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { MainActor.assumeIsolated { controller?.mouseDown(convert(e.locationInWindow, from: nil)) } }
    override func mouseDragged(with e: NSEvent) { MainActor.assumeIsolated { controller?.mouseDragged(convert(e.locationInWindow, from: nil)) } }
    override func mouseUp(with e: NSEvent) { MainActor.assumeIsolated { controller?.mouseUp(convert(e.locationInWindow, from: nil)) } }
}

/// `Hearth --snowtest <dir>`: scripted gestures against the real snow code (no mouse needed).
@MainActor
enum SnowTest {
    static func run(to dir: URL) {
        setvbuf(stdout, nil, _IOLBF, 0)                       // print each check as it happens
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let saved = Store.shared.yard
        let savedUnlocked = Store.shared.unlocked
        Store.shared.yard = Yard()
        Store.shared.unlocked = ["eyes", "nose", "smile", "arms", "scarf", "tophat", "mittens"]
        defer { Store.shared.yard = saved; Store.shared.unlocked = savedUnlocked }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "  ✓" : "  ✗", what); if !ok { failures += 1 } }

        let screen = NSScreen.main ?? NSScreen.screens[0]
        let s = SnowController(screen: screen, mode: .always)
        var heat: CGPoint? = nil
        s.fireCenter = { heat }
        s.begin(calm: true)
        func drag(_ from: CGPoint, _ to: CGPoint, steps: Int = 40) {
            s.mouseDown(from)
            for k in 1...steps { let u = CGFloat(k) / CGFloat(steps); s.mouseDragged(P(from.x + (to.x - from.x) * u, from.y + (to.y - from.y) * u)) }
            s.mouseUp(to)
        }
        var y: Yard { Store.shared.yard }

        s.mouseDown(P(700, 4)); s.mouseUp(P(700, 4))
        check(y.stacks.isEmpty, "a plain click on the snow doesn't leave a snowball")
        drag(P(500, 4), P(1100, 4))
        check(y.stacks.count == 1 && y.stacks[0].balls[0].r > 8, "rolling grows a ball (r=\(Int(y.stacks.first?.balls[0].r ?? 0)))")
        drag(P(300, 4), P(460, 4))
        check(y.stacks.count == 2 && y.stacks[1].balls[0].r < y.stacks[0].balls[0].r, "a second, smaller ball")
        let small = y.stacks[1], big = y.stacks[0]
        let sr = CGFloat(small.balls[0].r) * PX * UI.k, br = CGFloat(big.balls[0].r) * PX * UI.k
        s.mouseDown(P(CGFloat(small.x), 6 + sr))
        for k in 1...30 { let u = CGFloat(k) / 30; s.mouseDragged(P(CGFloat(small.x) + (CGFloat(big.x) - CGFloat(small.x)) * u, 6 + sr + (2 * br + sr + 60) * u)) }
        s.mouseUp(P(CGFloat(big.x), 2 * br + sr))
        check(y.stacks.count == 1 && y.stacks[0].balls.count == 2, "lifting the small ball onto the big one makes a snowman")
        check(y.stacks.first?.worn.contains("eyes") == true, "a new snowman gets coal eyes and a carrot nose")
        guard let id = s.mainSnowman else { print("no snowman"); exit(1) }
        s.toggle("mittens", on: id)
        check(y.stacks[0].worn.contains("arms"), "mittens put twig arms on too")
        s.toggle("arms", on: id)
        check(!y.stacks[0].worn.contains("mittens"), "taking the arms off takes the mittens too")
        for d in ["smile", "scarf", "tophat"] { s.toggle(d, on: id) }
        let worn = y.stacks[0].worn
        // lift the head off and put it back: the clothes stay
        let x0 = CGFloat(y.stacks[0].x), headTop = (s.rectOf(id)?.maxY ?? 100) - screen.visibleFrame.minY
        s.mouseDown(P(x0, headTop - 30 * UI.k)); for k in 1...20 { s.mouseDragged(P(x0 + CGFloat(k) * 8, headTop + CGFloat(k) * 6)) }
        s.mouseUp(P(x0 + 160, headTop + 120))
        check(y.stacks.count == 2 && Set(y.stacks[0].worn) == Set(worn), "lifting the head off keeps the body's clothes")
        check(Yard.decodeV1(x: 100).stacks.first?.x == 300, "old saved snowmen (art pixels) move to points")
        // roll a fresh ball (on untouched snow, from the right) into the nearest ball: it pops on top
        let before = y.stacks.count
        let nearest = y.stacks.map { CGFloat($0.x) }.max() ?? 0
        drag(P(nearest + 330, 4), P(nearest - 40, 4), steps: 80)
        check(y.stacks.count == before && y.stacks.contains { $0.balls.count == 2 && $0.balls[0].r >= $0.balls[1].r }, "rolling a ball into another stacks it, biggest at the bottom")
        if let r = s.panel.contentView?.layer {
            let img = Art.image(s.panel.frame.size, scale: 1) { ctx in
                NSColor(hex: 0x16204a).setFill(); NSBezierPath(rect: CGRect(x: 0, y: 0, width: 9999, height: 9999)).fill()
                r.render(in: ctx)
            }
            try? Art.savePNG(img, to: dir.appendingPathComponent("snowtest.png"))
        }
        if let target = s.mainSnowman {
            let n = y.stacks.count
            let balls = y.stacks.first { $0.id == target }?.balls.count ?? 0
            s.knockOver(target)
            check(y.stacks.count == n - 1 + balls && y.stacks.allSatisfy { $0.balls.count == 1 }, "a grumpy cat's knock leaves loose balls")
        }
        s.setMode(.off)
        check(!s.panel.isVisible && !s.panel.hitShape(P(x0, 4)), "Off hides the yard and catches no clicks")
        s.setMode(.always)
        s.setPaused(true)
        heat = P(screen.visibleFrame.minX + x0 + 60, screen.visibleFrame.minY + 40)
        RunLoop.main.run(until: Date().addingTimeInterval(4.2))
        check(y.stacks.allSatisfy { $0.melt == 0 }, "nothing melts while the Mac is locked or Hearth is hidden")
        s.setPaused(false)
        var secs = 0
        while Store.shared.yard.stacks.contains(where: { $0.balls.count >= 1 && abs(CGFloat($0.x) - x0) < 1 }) && secs < 200 {
            RunLoop.main.run(until: Date().addingTimeInterval(1.02)); secs += 1
            if secs % 15 == 0 { print("    t=\(secs)s", Store.shared.yard.stacks.map { "x=\(Int($0.x - Double(x0))) melt=\(String(format: "%.2f", $0.melt))" }) }
        }
        check(secs < 200, "beside the fire, the body melted in \(secs)s")

        // a fresh yard: easier snowballs, snow on windows, stopping the snowfall
        s.setMode(.off)
        Store.shared.yard = Yard()
        let s2 = SnowController(screen: screen, mode: .always)
        s2.fireCenter = { nil }
        s2.begin(calm: true)
        func drag2(_ from: CGPoint, _ to: CGPoint, steps: Int = 30) {
            s2.mouseDown(from)
            for k in 1...steps { let u = CGFloat(k) / CGFloat(steps); s2.mouseDragged(P(from.x + (to.x - from.x) * u, from.y + (to.y - from.y) * u)) }
            s2.mouseUp(to)
        }
        drag2(P(200, 4), P(380, 4))
        check(y.stacks.count == 1 && y.stacks[0].balls[0].r >= 6, "a short drag already makes a good snowball (r=\(Int(y.stacks.first?.balls[0].r ?? 0)))")
        drag2(P(700, 10), P(900, 70))
        check(y.stacks.count == 2 && y.stacks[1].balls[0].r >= 6, "a drag that wobbles upward still rolls (r=\(Int(y.stacks.last?.balls[0].r ?? 0)))")

        let vf = screen.visibleFrame
        var wins = [SnowController.WindowTop(id: 1, frame: CGRect(x: vf.minX + 300, y: vf.minY + 200, width: 700, height: 300), snowy: true)]
        s2.windowTops = { wins }
        s2.testScan()
        for _ in 0..<400 { s2.testStep(0.08) }
        check(s2.testLedgeSnow > 2, "snow settles on top of an open window (\(Int(s2.testLedgeSnow)) px of snow)")
        s2.setMode(.still)
        for _ in 0..<300 { s2.testStep(0.08) }
        check(s2.testFlakesAlive == 0 && !s2.isFalling, "Stop the Snowfall: the flakes in the air land and no more come")
        let ground0 = s2.testGroundSnow, ledge0 = s2.testLedgeSnow
        wins = [SnowController.WindowTop(id: 1, frame: CGRect(x: vf.minX + 450, y: vf.minY + 260, width: 700, height: 300), snowy: true)]
        s2.testScan()
        check(s2.testLedgeSnow == 0 && s2.testClumps > 0, "moving the window shakes its snow off")
        for _ in 0..<60 { s2.testStep(0.08) }
        check(s2.testClumps == 0 && s2.testGroundSnow > ground0 + ledge0 * 0.5,
              "the snow tumbles down onto the ground (+\(Int(s2.testGroundSnow - ground0)) of \(Int(ledge0)), \(s2.testClumps) in the air)")
        wins = [SnowController.WindowTop(id: 3, frame: vf, snowy: true)]
        s2.setMode(.always)
        s2.testScan()
        for _ in 0..<300 { s2.testStep(0.08) }
        check(s2.testLedgeSnow == 0, "full-screen windows don't catch snow")
        wins = [SnowController.WindowTop(id: 4, frame: CGRect(x: vf.minX + 300, y: vf.minY + 500, width: 400, height: 200), snowy: true),
                SnowController.WindowTop(id: 5, frame: CGRect(x: vf.minX + 100, y: vf.minY + 200, width: 900, height: 360), snowy: true)]
        s2.testScan()
        for _ in 0..<400 { s2.testStep(0.08) }
        check(s2.testLedgeSnow > 2, "a window behind another still catches snow where it shows")

        // edge cases
        func win(_ id: CGWindowID, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> SnowController.WindowTop {
            SnowController.WindowTop(id: id, frame: CGRect(x: vf.minX + x, y: vf.minY + y, width: w, height: h), snowy: true)
        }
        func snowFor(_ steps: Int) { for _ in 0..<steps { s2.testStep(0.08) } }
        wins = [win(6, 200, 300, 800, 300)]
        s2.testScan(); snowFor(400)
        let full = s2.testLedgeSnow(of: 6)
        wins = [win(6, 200, 300, 500, 300)]
        s2.testScan()
        check(s2.testLedgeSnow(of: 6) > 0 && s2.testLedgeSnow(of: 6) < full && s2.testClumps > 0,
              "narrowing a window keeps the snow on what's left; the cut-off part falls")
        snowFor(60)
        let clumpsBefore = s2.testClumps
        wins = []
        s2.testScan()
        check(s2.testLedgeCount == 0 && s2.testClumps <= clumpsBefore, "a window that goes away (closed, minimised, another Space) takes its snow quietly")
        wins = [win(8, 100, 450, 1200, 300), win(7, 300, 200, 600, 300)]          // 8 is in front, covering 7's top edge
        s2.testScan(); snowFor(400)
        check(s2.testLedgeSnow(of: 7) == 0 && s2.testLedgeSnow(of: 8) > 2, "a window whose top is hidden behind another catches nothing there")
        wins = [win(9, 300, vf.height - 300, 600, 300)]
        s2.testScan()
        check(s2.testLedgeCount == 0, "a window right under the menu bar gets no snow (there's no room to show it)")
        wins = [win(10, -400, 300, 800, 300)]
        s2.testScan(); snowFor(400)
        check(s2.testLedgeSnow(of: 10) > 1, "a window half off the screen catches snow on the half you can see")
        s2.clearGround()
        check(s2.testLedgeSnow == 0 && s2.testGroundSnow == 0, "Clear the Snow clears windows too")
        s2.setMode(.off)

        // grabbing snow: a generous strip, but not the whole screen
        Store.shared.yard = Yard()
        let s3 = SnowController(screen: screen, mode: .still)
        s3.fireCenter = { nil }
        s3.buildZone = { vf.minX...vf.maxX }
        s3.begin(calm: true)
        s3.panel.orderFrontRegardless()
        for _ in 0..<60 { s3.testStep(0.08) }
        check(s3.testFlakesAlive == 0 && s3.testGroundSnow > 0, "starting in Stopped: no flakes, but the snow on the ground is there")
        let gx = vf.width / 2
        check(s3.panel.hitShape(P(gx, 14)), "a press a little above the snow still catches it")
        check(!s3.panel.hitShape(P(gx, 60)), "a press well above the snow goes to whatever is underneath")
        s3.clearGround()
        check(!s3.panel.hitShape(P(gx, 4)), "no snow there: the press goes through")
        s3.setMode(.off)
        print(failures == 0 ? "all snow checks passed" : "\(failures) snow check(s) FAILED")
    }
}

extension Yard {
    /// Test helper: what an old (version 1) save looks like after loading.
    static func decodeV1(x: Double) -> Yard {
        let json = #"{"stacks":[{"x":\#(x),"balls":[{"r":4}]}]}"#
        return (try? JSONDecoder().decode(Yard.self, from: Data(json.utf8))) ?? Yard()
    }
}
