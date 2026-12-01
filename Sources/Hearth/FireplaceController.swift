import AppKit

@MainActor
final class FireplaceController {
    let panel = PetPanel(size: FireGeo.size)
    let view = PetView(size: FireGeo.size)
    private let flames = CALayer()
    private let flare = CALayer()
    private let boost = CALayer()
    private var flareFrames: [CGImage] = []
    private var heat = 0
    private var cool: DispatchWorkItem?
    /// Fired when the fire reaches full blaze (the cat gets a fright).
    var onBlaze: (() -> Void)?
    private var lights: [CALayer] = []
    private var calm = false
    var onMoveBegan: (() -> Void)?
    var onMoveEnded: (() -> Void)?

    init() {
        panel.contentView = view
        panel.hitShape = { FireGeo.hitRect.contains($0) }
        build()
        view.onClick = { [weak self] _ in self?.poke() }
        view.onDragBegan = { [weak self] in self?.onMoveBegan?() }
        view.onDragEnded = { [weak self] in
            guard let self else { return }
            Store.shared.setOrigin(self.panel.frame.origin, "fire")
            self.onMoveEnded?()
        }
    }

    private func build() {
        let r = view.root
        let full = CGRect(origin: .zero, size: FireGeo.size)

        let halo = L.image(FireArt.halo(), frame: full)
        L.flicker(halo, min: 0.65, max: 1.0, duration: 3.1, seed: 11)
        r.addSublayer(halo)

        boost.frame = full
        boost.contents = FireArt.halo()
        boost.opacity = 0
        r.addSublayer(boost)

        r.addSublayer(L.image(FireArt.base(), frame: full))

        let light = L.image(FireArt.firelight(), frame: full)
        L.flicker(light, min: 0.35, max: 1.0, duration: 1.7, seed: 12, steps: 12)
        r.addSublayer(light)

        // Fire: a pre-rendered flipbook, swapped ~16×/s by the render server.
        flames.frame = FireGeo.flameRect
        flames.contentsScale = Art.scale
        flames.anchorPoint = P(0.5, 0.05)
        flames.frame = FireGeo.flameRect
        let frames = FireArt.flameFrames(12)
        flames.contents = frames[0]
        let book = CAKeyframeAnimation(keyPath: "contents")
        book.values = frames
        book.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        book.calculationMode = .discrete
        book.duration = Double(frames.count) / 10
        book.repeatCount = .infinity
        flames.magnificationFilter = .nearest
        flames.add(L.cap(book, 10), forKey: "flipbook")
        r.addSublayer(flames)

        // Tall flames that lick up out of the arch when the fire is stoked.
        flareFrames = FireArt.flareFrames()
        flare.anchorPoint = P(0.5, 0)
        flare.frame = FireArt.flareRect
        flare.magnificationFilter = .nearest
        flare.contents = flareFrames[0]
        flare.isHidden = true
        flare.opacity = 0
        r.addSublayer(flare)

        // a few drifting sparks
        var rng = Rand(77)
        for i in 0..<4 {
            r.addSublayer(spark(rng: &rng, delay: Double(i) * 0.55))
        }

        r.addSublayer(L.image(FireArt.logs(), frame: full))

        let embers = L.image(FireArt.embers(), frame: full)
        L.flicker(embers, min: 0.45, max: 1.0, duration: 2.2, seed: 13)
        r.addSublayer(embers)

        // twinkling garland bulbs
        for (i, p) in FireGeo.garlandLights.enumerated() {
            let l = L.image(TreeArt.lightSprite([0, 1, 0, 3][i % 4]), frame: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
            L.pulse(l, key: "opacity", from: 0.35, to: 1, duration: 1.3 + Double(i % 3) * 0.35, offset: Double(i) * 0.41)
            r.addSublayer(l)
            lights.append(l)
        }
    }

    private func spark(rng: inout Rand, delay: Double, burst: Bool = false) -> CALayer {
        let l = L.image(Pix.ember, frame: CGRect(x: 0, y: 0, width: 6, height: 6))
        let x0 = FireGeo.o.x + rng.range(70, 110), y0 = FireGeo.o.y + 34
        let dx = rng.range(-14, 14)
        l.position = P(x0, y0)
        l.opacity = 0
        let path = CGMutablePath()
        path.move(to: P(x0, y0))
        path.addCurve(to: P(x0 + dx, FireGeo.o.y + rng.range(88, 100)),
                      control1: P(x0 + dx * 0.2 + rng.range(-6, 6), y0 + 20), control2: P(x0 + dx * 1.2, y0 + 44))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        let op = CAKeyframeAnimation(keyPath: "opacity")
        op.values = [0, 1, 0.8, 0]
        op.keyTimes = [0, 0.1, 0.6, 1]
        let g = CAAnimationGroup()
        g.animations = [move, op]
        g.duration = Double(rng.range(1.3, 2.0))
        if burst {
            g.beginTime = CACurrentMediaTime() + delay
            g.fillMode = .backwards
        } else {
            g.repeatCount = .infinity
            g.timeOffset = delay
            // long idle gap between sparks so they feel occasional
            g.duration += 1.4
            move.duration = g.duration - 1.4
            op.duration = g.duration - 1.4
        }
        l.add(L.cap(g, 24), forKey: "spark")
        return l
    }

    /// A spark that escapes the fireplace and arcs out onto the floor.
    private func escapeSpark(rng: inout Rand, delay: Double) -> CALayer {
        let l = L.image(Pix.ember, frame: CGRect(x: 0, y: 0, width: 6, height: 6))
        let x0 = FireGeo.o.x + rng.range(72, 108), y0 = FireGeo.o.y + rng.range(40, 70)
        let dir: CGFloat = rng.unit() < 0.5 ? -1 : 1
        let x1 = min(max(x0 + dir * rng.range(50, 125), 6), FireGeo.size.width - 6)
        let y1 = rng.range(3, 14)
        l.position = P(x1, y1)
        l.opacity = 0
        let path = CGMutablePath()
        path.move(to: P(x0, y0))
        path.addQuadCurve(to: P(x1, y1), control: P(x0 + (x1 - x0) * 0.35, y0 + rng.range(55, 95)))
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.duration = 0.9
        move.timingFunction = CAMediaTimingFunction(name: .easeIn)
        let op = CAKeyframeAnimation(keyPath: "opacity")
        op.values = [0, 1, 1, 0.8, 0]
        op.keyTimes = [0, 0.05, 0.45, 0.75, 1]
        op.duration = 2.0
        let g = CAAnimationGroup()
        g.animations = [move, op]
        g.duration = 2.0
        g.beginTime = CACurrentMediaTime() + delay
        g.fillMode = .backwards
        l.add(g, forKey: "escape")
        return l
    }

    /// Click the fire: every click stokes it higher. Past a few clicks the flames
    /// spill out of the arch and sparks jump onto the floor. It calms down by itself.
    func poke() {
        heat = min(5, heat + 1)
        applyHeat()
        let pop = CAKeyframeAnimation(keyPath: "transform.scale.y")
        pop.values = [0, 0.22, 0]
        pop.isAdditive = true
        pop.duration = 0.35
        flames.add(pop, forKey: "pop")

        var rng = Rand(UInt64(CACurrentMediaTime() * 1000))
        for i in 0..<(3 + heat * 2) {
            let s = spark(rng: &rng, delay: Double(i) * 0.035, burst: true)
            view.root.addSublayer(s)
            after(2.4) { s.removeFromSuperlayer() }
        }
        if heat >= 3 {
            for i in 0..<((heat - 2) * 3) {
                let s = escapeSpark(rng: &rng, delay: Double(i) * 0.06)
                view.root.addSublayer(s)
                after(2.6) { s.removeFromSuperlayer() }
            }
        }
        if heat == 5 { onBlaze?() }
        scheduleCool()
    }

    private func scheduleCool() {
        cool?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.heat > 0 else { return }
                self.heat -= 1
                self.applyHeat()
                if self.heat > 0 { self.scheduleCool() }
            }
        }
        cool = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (heat >= 4 ? 1.6 : 1.1), execute: w)
    }

    private func applyHeat() {
        let h = CGFloat(heat)
        if heat >= 2 && flare.isHidden {
            L.noActions { flare.isHidden = false; flare.opacity = 0 }
            let book = CAKeyframeAnimation(keyPath: "contents")
            book.values = flareFrames
            book.keyTimes = (0...flareFrames.count).map { NSNumber(value: Double($0) / Double(flareFrames.count)) }
            book.calculationMode = .discrete
            book.duration = Double(flareFrames.count) / 12
            book.repeatCount = .infinity
            flare.add(L.cap(book, 12), forKey: "flipbook")
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        flames.transform = CATransform3DMakeScale(1 + h * 0.03, 1 + h * 0.08, 1)
        flare.opacity = heat <= 1 ? 0 : Float(min(1, (h - 1) * 0.32))
        flare.transform = CATransform3DMakeScale(1, 0.6 + h * 0.08, 1)
        boost.opacity = Float(h * 0.2)
        CATransaction.commit()
        if heat <= 1 && !flare.isHidden {
            after(0.4) { [weak self] in
                guard let self, self.heat <= 1 else { return }
                L.noActions { self.flare.isHidden = true }
                self.flare.removeAnimation(forKey: "flipbook")
            }
        }
    }

    func setCalm(_ on: Bool) {
        calm = on
        for l in lights { l.speed = on ? 0 : 1 }
    }
}
