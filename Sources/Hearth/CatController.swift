import AppKit

@MainActor
final class CatController: NSObject {
    enum State { case idle, walking, sitting, sleeping, carried, purring }

    struct Sprites {
        let sitOpen = CatArt.sit(eyes: .open)
        let sitBlink = CatArt.sit(eyes: .closed)
        let sitHappy = CatArt.sit(eyes: .happy)
        let sitSleepy = CatArt.sit(eyes: .sleepy)
        let sitGrumpy = CatArt.sit(eyes: .grumpy)
        let tail = CatArt.sitTail()
        let walk = (0..<6).map { CatArt.walk($0, of: 6, run: false) }
        let run = (0..<6).map { CatArt.walk($0, of: 6, run: true) }
        let sleep = CatArt.sleep()
        let wave = [CatArt.wave(0), CatArt.wave(1)]
        let up = [CatArt.pawsUp(0), CatArt.pawsUp(1)]
        let shSit = CatArt.shadow(rx: 30)
        let shWalk = CatArt.shadow(rx: 34)
        let shSleep = CatArt.shadow(rx: 42)
    }

    let panel = PetPanel(size: CatGeo.window)
    let view = PetView(size: CatGeo.window)
    private lazy var s = Sprites()

    private let swing = CALayer()
    private let flip = CALayer()
    private let shadow = CALayer()
    private let tail = CALayer()
    private let body = CALayer()
    private let fx = CALayer()

    private(set) var state: State = .idle
    private var facingRight = true
    private var link: CADisplayLink?
    private var walkFrom = CGPoint.zero, walkTo = CGPoint.zero
    private var walkStart: CFTimeInterval = 0, walkDur: CFTimeInterval = 1
    private var pending: DispatchWorkItem?
    private var petCount = 0
    private var arriveAction: (() -> Void)?

    // MARK: Mood
    /// How bothered she is (0…10). Being dragged around, made to get up again and again, petted nonstop or
    /// startled adds up; it fades while she's left alone (faster while she sleeps).
    private(set) var annoyance: Double = 0
    private var moodTimer: Timer?
    private var rampaging = false
    var isGrumpy: Bool { annoyance >= 4 }
    /// She just got grumpy (time to warn you).
    var onGrumpy: (() -> Void)?
    /// She's fed up: go knock a snowman over? Returns false if there's no snowman to take it out on.
    var onRampage: (() -> Bool)?

    private static let angerImage: CGImage = {
        var c = Canvas(7, 7)
        c.pattern([".R...R.", "RR...RR", ".......", ".......", ".......", "RR...RR", ".R...R."], at: 0, 0, ["R": rgb(0xE5383B)])
        return c.image()
    }()

    /// Where the cat should go (window origin) and where the fire's centre is.
    var target: (() -> CGPoint)?
    var fireCenterX: (() -> CGFloat)?

    override init() {
        super.init()
        panel.contentView = view
        panel.hitShape = { p in CGRect(x: 14, y: 2, width: 92, height: 108).contains(p) }

        let full = CGRect(origin: .zero, size: CatGeo.size)
        for l in [swing, flip, shadow, tail, body, fx] {
            l.frame = full
            l.contentsScale = Art.scale
            l.contentsGravity = .resize
            l.magnificationFilter = .nearest
        }
        swing.anchorPoint = P(0.5, 0.85)
        swing.frame = full
        tail.anchorPoint = CatArt.tailAnchor
        tail.frame = full
        body.anchorPoint = P(0.5, 0.08)
        body.frame = full
        flip.addSublayer(shadow)
        flip.addSublayer(tail)
        flip.addSublayer(body)
        swing.addSublayer(flip)
        view.root.addSublayer(swing)
        view.root.addSublayer(fx)

        view.onClick = { [weak self] _ in self?.pet() }
        view.onDragBegan = { [weak self] in self?.pickUp() }
        view.onDragEnded = { [weak self] in self?.putDown() }
    }

    // MARK: Poses

    private func face(right: Bool) {
        facingRight = right
        L.noActions { flip.transform = right ? CATransform3DIdentity : CATransform3DMakeScale(-1, 1, 1) }
    }

    private func clearPose() {
        body.removeAllAnimations()
        tail.removeAllAnimations()
        fx.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    private func fade() {
        let t = CATransition()
        t.type = .fade
        t.duration = 0.18
        body.add(t, forKey: "fade")
    }

    private func poseSit(eyes: Eyes = .open, blink: Bool = true) {
        L.noActions {
            clearPose()
            fade()
            tail.isHidden = false
            shadow.contents = s.shSit
            switch eyes {
            case .happy: body.contents = s.sitHappy
            case .sleepy: body.contents = s.sitSleepy
            case .grumpy: body.contents = s.sitGrumpy
            default: body.contents = isGrumpy ? s.sitGrumpy : s.sitOpen
            }
        }
        if isGrumpy && (eyes == .open || eyes == .grumpy) { anger(loop: true); return }
        if blink && eyes == .open {
            let b = CAKeyframeAnimation(keyPath: "contents")
            b.values = [s.sitOpen, s.sitBlink, s.sitOpen]
            b.keyTimes = [0, 0.93, 0.965, 1]
            b.calculationMode = .discrete
            b.duration = 4.3
            b.repeatCount = .infinity
            body.add(L.cap(b), forKey: "blink")
        }
        let sway = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        sway.values = [0, 0.13, -0.04, 0.08, 0]
        sway.keyTimes = [0, 0.3, 0.55, 0.8, 1]
        sway.duration = 3.4
        sway.repeatCount = .infinity
        sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        tail.add(L.cap(sway), forKey: "sway")
        L.pulse(body, key: "transform.scale.y", from: 1, to: 1.015, duration: 1.6)
    }

    private func poseWalk(run: Bool, cycle: CFTimeInterval) {
        L.noActions {
            clearPose()
            tail.isHidden = true
            shadow.contents = s.shWalk
            body.contents = (run ? s.run : s.walk)[0]
        }
        let frames = run ? s.run : s.walk
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = frames
        a.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        a.calculationMode = .discrete
        a.duration = cycle
        a.repeatCount = .infinity
        body.add(L.cap(a, 30), forKey: "walk")
    }

    private func poseSleep() {
        L.noActions {
            clearPose()
            fade()
            tail.isHidden = true
            shadow.contents = s.shSleep
            body.contents = s.sleep
        }
        let breathe = CABasicAnimation(keyPath: "transform")
        breathe.fromValue = CATransform3DIdentity
        breathe.toValue = CATransform3DMakeScale(1.012, 1.045, 1)
        breathe.duration = 2.1
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        body.add(L.cap(breathe, 15), forKey: "breathe")
        addZzz()
    }

    private func addZzz() {
        let headX: CGFloat = facingRight ? CatGeo.sleepHead.x + 8 : CatGeo.size.width - CatGeo.sleepHead.x - 8
        let dir: CGFloat = facingRight ? 1 : -1
        for i in 0..<3 {
            let t = L.image(Pix.zee, frame: CGRect(x: 0, y: 0, width: 21, height: 21))
            t.position = P(headX, 70)
            t.opacity = 0
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = P(headX + dir * 4, 70)
            move.toValue = P(headX + dir * 16, 108)
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0, 1, 1, 0]
            op.keyTimes = [0, 0.2, 0.7, 1]
            let sc = CABasicAnimation(keyPath: "transform.scale")
            sc.fromValue = 0.45; sc.toValue = CGFloat(0.7 + 0.15 * Double(i))
            let g = CAAnimationGroup()
            g.animations = [move, op, sc]
            g.duration = 3.6
            g.repeatCount = .infinity
            g.timeOffset = Double(i) * 1.2
            t.add(L.cap(g), forKey: "zzz")
            fx.addSublayer(t)
        }
    }

    private func hearts(_ n: Int = 3) {
        let headX: CGFloat = facingRight ? CatGeo.sitHead.x : CatGeo.size.width - CatGeo.sitHead.x
        for i in 0..<n {
            let h = L.image(Pix.heart, frame: CGRect(x: headX - 13.5, y: 98, width: 27, height: 24))
            h.opacity = 0
            let move = CABasicAnimation(keyPath: "position")
            move.fromValue = P(headX + CGFloat(i % 3 - 1) * 6, 100)
            move.toValue = P(headX + CGFloat(i % 3 - 1) * 20 + CGFloat(i / 3) * 6, 140)
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0, 1, 0]
            op.keyTimes = [0, 0.25, 1]
            let sc = CAKeyframeAnimation(keyPath: "transform.scale")
            sc.values = [0.3, 1.1, 0.9]
            let g = CAAnimationGroup()
            g.animations = [move, op, sc]
            g.duration = 1.3
            g.beginTime = CACurrentMediaTime() + Double(i) * 0.22
            g.fillMode = .backwards
            h.add(g, forKey: "heart")
            fx.addSublayer(h)
            after(2.2) { h.removeFromSuperlayer() }
        }
    }

    // MARK: Behaviour

    func place(at origin: CGPoint) {
        panel.setFrameOrigin(origin)
    }

    func goToFire(after delay: Double) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.rampaging, let t = self.target?() else { return }   // a rampage finishes first
                self.arriveAction = nil
                self.walk(to: t)
            }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    private func schedule(_ delay: Double, _ f: @escaping @MainActor (CatController) -> Void) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { if let self { f(self) } }
        }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    /// The fireplace started moving: wake up and watch.
    func fireStartedMoving() {
        guard state == .sleeping || state == .sitting || state == .idle else { return }
        annoy(state == .sleeping ? 1.5 : 1)                  // woken up to follow the fire again
        pending?.cancel()
        state = .sitting
        poseSit(eyes: .open)
    }

    func walk(to target: CGPoint, run forceRun: Bool? = nil) {
        stopLink()
        let from = panel.frame.origin
        let dx = target.x - from.x, dy = target.y - from.y
        let dist = hypot(dx, dy)
        if dist < 3 { arrive(); return }
        if abs(dx) > 2 { face(right: dx > 0) }
        let run = forceRun ?? (dist > 340)
        var speed: CGFloat = run ? 210 : 72
        speed = max(speed, dist / 5)
        let stride: CGFloat = run ? 7.8 : 5.1
        let cycle = max(0.2, Double(4 * stride / speed))
        poseWalk(run: run, cycle: cycle)
        walkFrom = from
        walkTo = target
        walkDur = Double(dist / speed)
        walkStart = CACurrentMediaTime()
        state = .walking
        let l = view.displayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let t = min(1, (CACurrentMediaTime() - walkStart) / walkDur)
        let p = P(walkFrom.x + (walkTo.x - walkFrom.x) * t, walkFrom.y + (walkTo.y - walkFrom.y) * t)
        panel.setFrameOrigin(P(p.x.rounded(), p.y.rounded()))
        if t >= 1 {
            stopLink()
            arrive()
        }
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    private func arrive() {
        if let a = arriveAction { arriveAction = nil; a(); return }
        Store.shared.setOrigin(panel.frame.origin, "cat")
        if let fx = fireCenterX?() { face(right: fx > panel.frame.midX) }
        state = .sitting
        poseSit(eyes: .open)
        schedule(Double.random(in: 9...15)) { $0.getSleepy() }
    }

    private func getSleepy() {
        poseSit(eyes: .sleepy, blink: false)
        schedule(Double.random(in: 3...5)) { c in
            c.state = .sleeping
            c.poseSleep()
        }
    }

    /// A looping pose made of whole-body frames.
    private func poseLoop(_ frames: [CGImage], fps: Double, showTail: Bool) {
        L.noActions {
            clearPose()
            tail.isHidden = !showTail
            shadow.contents = s.shSit
            body.contents = frames[0]
        }
        if frames.count > 1 {
            let a = CAKeyframeAnimation(keyPath: "contents")
            a.values = frames
            a.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
            a.calculationMode = .discrete
            a.duration = Double(frames.count) / fps
            a.repeatCount = .infinity
            body.add(L.cap(a, Float(fps * 2)), forKey: "loop")
        }
        if showTail {
            let sway = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            sway.values = [0, 0.18, -0.06, 0.12, 0]
            sway.duration = 1.4
            sway.repeatCount = .infinity
            tail.add(L.cap(sway), forKey: "sway")
        }
    }

    private func hop(_ height: CGFloat = 9) {
        let h = CAKeyframeAnimation(keyPath: "position.y")
        h.values = [0, height, 0, height / 3, 0]
        h.keyTimes = [0, 0.35, 0.65, 0.82, 1]
        h.isAdditive = true
        h.duration = 0.4
        body.add(h, forKey: "hop")
        tail.add(h, forKey: "hop")
    }

    /// Each click in quick succession gets a bigger reaction:
    /// purr → wave → paws up → grabby paws.
    private func pet() {
        guard state != .walking, state != .carried, !rampaging else { return }
        if isGrumpy {                                        // not now: a hiss instead of a purr
            pending?.cancel()
            state = .sitting
            poseSit(eyes: .grumpy, blink: false)
            hop(5)
            anger(loop: false)
            annoy(0.8)
            schedule(Double.random(in: 10...16)) { $0.getSleepy() }
            return
        }
        petCount += 1
        if petCount > 4 { annoy(0.6) }
        state = .purring
        switch petCount {
        case 1:
            poseSit(eyes: .happy, blink: false)
            hearts(2)
        case 2:
            poseLoop(s.wave, fps: 4, showTail: true)
            hearts(3)
        case 3, 4:
            poseLoop([s.up[0]], fps: 1, showTail: false)
            hop()
            hearts(4)
        default:
            poseLoop(s.up, fps: 7, showTail: false)
            hop(12)
            hearts(6)
        }
        schedule(2.8) { c in
            c.petCount = 0
            c.state = .sitting
            c.poseSit(eyes: .open)
            c.schedule(Double.random(in: 8...12)) { $0.getSleepy() }
        }
    }

    /// The fire roared: jump, "!", then settle back down.
    func startle() {
        guard !rampaging, state == .sleeping || state == .sitting || state == .idle || state == .purring else { return }
        annoy(1)
        petCount = 0
        state = .sitting
        poseSit(eyes: .open, blink: false)
        hop(12)
        let headX: CGFloat = facingRight ? CatGeo.sitHead.x : CatGeo.size.width - CatGeo.sitHead.x
        let bang = L.image(Pix.exclaim, frame: CGRect(x: headX - 7.5, y: 112, width: 15, height: 30))
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.2, 1.25, 1, 1, 0.2]
        pop.keyTimes = [0, 0.12, 0.25, 0.85, 1]
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.1, 0.85, 1]
        let g = CAAnimationGroup()
        g.animations = [pop, fade]
        g.duration = 1.4
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false
        bang.add(g, forKey: "bang")
        fx.addSublayer(bang)
        after(1.5) { bang.removeFromSuperlayer() }
        schedule(7) { $0.getSleepy() }
    }

    private func pickUp() {
        pending?.cancel()
        stopLink()
        arriveAction = nil
        rampaging = false
        annoy(2.5, canRampage: false)                        // she does not like being picked up (revenge comes once she's down)
        state = .carried
        poseSit(eyes: .open, blink: false)
        let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        a.values = [0, 0.12, -0.1, 0.06, -0.04, 0]
        a.duration = 1.2
        a.repeatCount = .infinity
        swing.add(a, forKey: "swing")
    }

    private func putDown() {
        swing.removeAnimation(forKey: "swing")
        state = .sitting
        poseSit(eyes: .open)
        if rampageIfFedUp() { return }                       // put down, fed up: off to the snowman
        goToFire(after: 0.8)
    }

    // MARK: Mood

    private func annoy(_ amount: Double, canRampage: Bool = true) {
        guard !rampaging else { return }
        let was = isGrumpy
        annoyance = min(10, annoyance + amount)
        if !was && isGrumpy { onGrumpy?() }
        if canRampage { rampageIfFedUp() }
        startMoodTimer()
    }

    @discardableResult
    private func rampageIfFedUp() -> Bool {
        guard annoyance >= 7, !rampaging, state != .carried, onRampage?() == true else { return false }
        rampaging = true
        return true
    }

    private func startMoodTimer() {
        guard moodTimer == nil else { return }
        let t = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let was = self.isGrumpy
                self.annoyance = max(0, self.annoyance - (self.state == .sleeping ? 1.2 : 0.5))
                if was && !self.isGrumpy && self.state == .sitting { self.poseSit(eyes: .open) }   // cheered up
                if self.annoyance == 0 { self.moodTimer?.invalidate(); self.moodTimer = nil }
            }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        moodTimer = t
    }

    /// 💢 over her head: a quick pop, or a slow pulse while she stays grumpy.
    private func anger(loop: Bool) {
        let headX: CGFloat = facingRight ? CatGeo.sitHead.x + 14 : CatGeo.size.width - CatGeo.sitHead.x - 14
        let m = L.image(CatController.angerImage, frame: CGRect(x: headX - 10.5, y: 96, width: 21, height: 21))
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.4, 1.2, 0.95, 1.1, 0.95]
        pop.duration = loop ? 1.6 : 0.6
        if loop { pop.repeatCount = .infinity } else { pop.fillMode = .forwards; pop.isRemovedOnCompletion = false }
        m.add(L.cap(pop), forKey: "anger")
        fx.addSublayer(m)
        if !loop { after(1.2) { m.removeFromSuperlayer() } }
    }

    /// Fed up: march over to the snowman, pounce, knock it down, then stalk back to the fire, feeling better.
    func rampage(to target: CGPoint, knock: @escaping () -> Void) {
        pending?.cancel()
        rampaging = true
        arriveAction = { [weak self] in
            guard let self else { return }
            self.state = .purring
            self.poseLoop(self.s.up, fps: 8, showTail: false)
            self.hop(16)
            self.anger(loop: false)
            after(0.35) { knock() }
            self.schedule(1.7) { c in
                c.annoyance = 0
                c.rampaging = false
                c.state = .sitting
                c.poseSit(eyes: .happy, blink: false)
                c.goToFire(after: 1.3)
            }
        }
        walk(to: target, run: true)
    }

    var moodText: String {
        if rampaging { return "Mood: on a rampage 😾" }
        if isGrumpy { return "Mood: grumpy 😾 — let her rest" }
        if annoyance >= 2 { return "Mood: a little bothered" }
        return "Mood: content 😺"
    }

    /// New coat: redraw her sprites and put her back in the same pose.
    func recolor() {
        s = Sprites()
        switch state {
        case .sleeping: poseSleep()
        case .walking: break                               // the next pose picks up the new colours
        default: poseSit(eyes: .open, blink: state != .carried)
        }
    }

    /// Pause / resume all render-server animations (screen asleep, hidden...).
    func setPaused(_ paused: Bool) {
        paused ? L.pause(view.root) : L.resume(view.root)
    }
}
