import AppKit

@MainActor
final class TreeController {
    let panel = PetPanel(size: TreeGeo.size)
    let view = PetView(size: TreeGeo.size)
    private let giftsLayer = CALayer()
    private let treeGroup = CALayer()
    private var jolly = 0
    private var shakeDir: CGFloat = 1
    private var calmDown: DispatchWorkItem?
    private let starLayer = CALayer()
    private var lightLayers: [CALayer] = []
    private var nodes: [UUID: GiftNode] = [:]

    /// Called when a gift is opened, with the gift and its frame in screen coordinates.
    var onOpen: ((Gift, CGRect) -> Void)?

    struct GiftNode {
        let gift: Gift
        let container: CALayer
        let body: CALayer
        let lid: CALayer
        let frame: CGRect
    }

    init() {
        panel.contentView = view
        panel.hitShape = { [weak self] p in
            TreeGeo.contains(p) || (self?.giftAt(p) != nil)
        }
        build()
        view.canDrag = { [weak self] p in self?.giftAt(p) == nil }
        view.onClick = { [weak self] p in self?.click(p) }
        view.onDragEnded = { [weak self] in
            guard let self else { return }
            Store.shared.setOrigin(self.panel.frame.origin, "tree")
        }
    }

    private func build() {
        let r = view.root
        let full = CGRect(origin: .zero, size: TreeGeo.size)
        treeGroup.frame = full
        r.addSublayer(treeGroup)
        treeGroup.addSublayer(L.image(TreeArt.tree(), frame: full))

        let sprites = (0..<5).map { TreeArt.lightSprite($0) }
        var rng = Rand(5)
        for (p, i) in TreeGeo.lights {
            let l = L.image(sprites[i], frame: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
            L.pulse(l, key: "opacity", from: 0.25, to: 1, duration: Double(rng.range(0.9, 2.2)), offset: Double(rng.range(0, 2)))
            treeGroup.addSublayer(l)
            lightLayers.append(l)
        }

        let glow = L.image(TreeArt.starGlow(), frame: CGRect(x: TreeGeo.star.x - 45, y: TreeGeo.star.y - 45, width: 90, height: 90))
        L.pulse(glow, key: "opacity", from: 0.45, to: 1, duration: 1.8)
        L.pulse(glow, key: "transform.scale", from: 0.85, to: 1.08, duration: 1.8)
        treeGroup.addSublayer(glow)

        starLayer.contents = TreeArt.star()
        starLayer.contentsScale = Art.scale
        starLayer.frame = CGRect(x: TreeGeo.star.x - 19.5, y: TreeGeo.star.y - 19.5, width: 39, height: 39)
        starLayer.magnificationFilter = .nearest
        treeGroup.addSublayer(starLayer)

        giftsLayer.frame = full
        r.addSublayer(giftsLayer)

        for g in Store.shared.gifts { addGift(g, animated: false) }
    }

    // MARK: Gifts

    var freeSlot: Int? {
        let used = Set(nodes.values.map(\.gift.slot))
        // fill the front row first so new gifts are easy to see
        return [4, 5, 3, 6, 2, 0, 1].first { !used.contains($0) }
    }

    func addGift(_ g: Gift, animated: Bool) {
        guard g.slot < TreeGeo.slots.count, nodes[g.id] == nil else { return }
        let parts = GiftArt.parts(for: g)
        let dm = parts.dims
        let W = dm.W, H = dm.H
        var (base, z) = TreeGeo.slots[g.slot]
        // an envelope in the back row would hide behind the presents: it's tucked into the lowest branches instead
        if g.mission?.isNote == true && z < 3 { base.y += 11 * PX; z = 4 }

        let c = CALayer()
        c.bounds = CGRect(x: 0, y: 0, width: W, height: H)
        c.anchorPoint = P(0.5, 0)
        c.position = base
        c.zPosition = z

        if g.rarity != .common {
            let glowSize = W * (g.rarity == .legendary ? 2.6 : 2.0)
            let glow = L.image(Art.glow(glowSize, NSColor(hex: g.rarity == .legendary ? 0xff6a5a : 0xffd76a).a(0.55), hardness: 0.2),
                               frame: CGRect(x: W / 2 - glowSize / 2, y: dm.bodyH / 2 - glowSize / 2, width: glowSize, height: glowSize))
            L.pulse(glow, key: "opacity", from: 0.35, to: 1, duration: 1.4)
            c.addSublayer(glow)
        }

        let body = L.image(parts.body, frame: CGRect(x: 0, y: 0, width: W, height: dm.bodyH))
        let lid = L.image(parts.lid, frame: CGRect(x: 0, y: dm.bodyH - dm.overlap, width: W, height: dm.lidH))
        c.addSublayer(body)
        c.addSublayer(lid)

        if g.rarity != .common {
            for k in 0..<2 {
                let s = L.image(Pix.sparkle, frame: CGRect(x: k == 0 ? W - 9 : -6, y: k == 0 ? dm.bodyH + 6 : dm.bodyH * 0.4, width: 15, height: 15))
                s.opacity = 0
                let a = CAKeyframeAnimation(keyPath: "opacity")
                a.values = [0, 1, 0, 0]
                a.keyTimes = [0, 0.15, 0.3, 1]
                a.duration = 2.4
                a.repeatCount = .infinity
                a.timeOffset = Double(k) * 1.2
                s.add(L.cap(a), forKey: "twinkle")
                c.addSublayer(s)
            }
        }

        // "pick me" wiggle every few seconds
        var rng = Rand(g.seed)
        let wig = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wig.values = [0, 0, 0.07, -0.07, 0.05, -0.03, 0]
        wig.keyTimes = [0, 0.86, 0.89, 0.92, 0.95, 0.975, 1]
        wig.duration = Double(rng.range(6, 10))
        wig.repeatCount = .infinity
        wig.timeOffset = Double(rng.range(0, 6))
        c.add(L.cap(wig, 24), forKey: "wiggle")

        giftsLayer.addSublayer(c)
        let frame = CGRect(x: base.x - W / 2, y: base.y, width: W, height: H)
        nodes[g.id] = GiftNode(gift: g, container: c, body: body, lid: lid, frame: frame)

        if animated { drop(c, to: base) }
    }

    private func drop(_ c: CALayer, to base: CGPoint) {
        let startY = TreeGeo.size.height + 20
        let fall = CAKeyframeAnimation(keyPath: "position.y")
        fall.values = [startY, base.y, base.y + 14, base.y, base.y + 4, base.y]
        fall.keyTimes = [0, 0.55, 0.7, 0.82, 0.91, 1]
        fall.timingFunctions = [CAMediaTimingFunction(name: .easeIn), CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn),
                                CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        fall.duration = 1.1
        let squash = CAKeyframeAnimation(keyPath: "transform.scale.y")
        squash.values = [1.08, 1.08, 0.82, 1.05, 0.97, 1]
        squash.keyTimes = [0, 0.54, 0.6, 0.74, 0.88, 1]
        squash.duration = 1.1
        c.add(fall, forKey: "drop")
        c.add(squash, forKey: "squash")
        after(0.62) { [weak self] in
            guard let self else { return }
            self.burst(at: P(base.x, base.y + 6), colors: [0xffe9a0, 0xffffff, 0xffd76a], sprite: Pix.sparkle, count: 40, speed: 70, gravity: -40)
        }
    }

    func giftAt(_ p: CGPoint) -> GiftNode? {
        nodes.values.filter { $0.frame.contains(p) }.max { $0.container.zPosition < $1.container.zPosition }
    }

    private func click(_ p: CGPoint) {
        if let n = giftAt(p) { open(n); return }
        poke()
    }

    /// Opens a gift under the tree as if it were clicked. False if it isn't there (yet): still in the sleigh, say.
    func open(gift id: UUID) -> Bool {
        guard let n = nodes[id] else { return false }
        open(n)
        return true
    }

    /// Tap the tree: it gets jollier with every tap — it shakes harder, snow falls
    /// off the branches, and at full jolly the star bursts and the tree hops.
    private func poke() {
        jolly = min(5, jolly + 1)
        // springy wobble: swings toward a random side, overshoots, and settles
        shakeDir = Bool.random() ? 1 : -1
        let A = (2 + CGFloat(jolly) * 1.6) * shakeDir
        let steps = 14
        let shake = CAKeyframeAnimation(keyPath: "position.x")
        shake.values = (0...steps).map { k -> CGFloat in
            let t = CGFloat(k) / CGFloat(steps)
            return k == steps ? 0 : A * exp(-4.2 * t) * sin(t * .pi * 5.2)
        }
        shake.calculationMode = .cubic
        shake.isAdditive = true
        shake.duration = 0.55 + Double(jolly) * 0.06
        treeGroup.add(shake, forKey: "shake")
        // the tips rustle a little after the trunk moves
        let rustle = CAKeyframeAnimation(keyPath: "transform.scale.y")
        rustle.values = [0, 0.012 * CGFloat(jolly), -0.008 * CGFloat(jolly), 0.004 * CGFloat(jolly), 0]
        rustle.calculationMode = .cubic
        rustle.isAdditive = true
        rustle.beginTime = CACurrentMediaTime() + 0.05
        rustle.duration = 0.5
        treeGroup.add(rustle, forKey: "rustle")

        let spin = CABasicAnimation(keyPath: "transform.rotation.y")
        spin.fromValue = 0
        spin.toValue = CGFloat.pi * (jolly >= 3 ? 4 : 2)
        spin.duration = jolly >= 3 ? 1.1 : 0.8
        spin.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        starLayer.add(spin, forKey: "spin")

        for (i, l) in lightLayers.enumerated() {
            let a = CABasicAnimation(keyPath: "transform.scale")
            a.fromValue = 1; a.toValue = 1 + 0.35 * CGFloat(jolly)
            a.duration = 0.16; a.autoreverses = true
            a.beginTime = CACurrentMediaTime() + Double(i) * 0.02
            l.add(a, forKey: "pop")
        }
        burst(at: TreeGeo.star, colors: [0xfff3b0, 0xffffff], sprite: Pix.sparkle, count: 10 + jolly * 6, speed: 50 + CGFloat(jolly) * 12, gravity: -30)
        if jolly >= 2 { snowfall(amount: jolly) }
        if jolly == 5 {
            let hop = CAKeyframeAnimation(keyPath: "position.y")
            hop.values = [0, 12, 0, 3, 0]
            hop.keyTimes = [0, 0.3, 0.6, 0.8, 1]
            hop.isAdditive = true
            hop.duration = 0.55
            treeGroup.add(hop, forKey: "hop")
            giftsLayer.add(hop, forKey: "hop")
            burst(at: TreeGeo.star, colors: [0xff5e5e, 0xffd76a, 0x7dff9a, 0x6cb8ff, 0xffffff],
                  sprite: Pix.confetti, count: 70, speed: 140, gravity: -260, spin: true)
        }
        calmDown?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.jolly = 0 } }
        calmDown = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: w)
    }

    /// Snow shaken off the branches. Each flake starts from a random spot on the
    /// branches at a slightly different moment, flutters side to side as it falls,
    /// drifts the way the tree was shaken, lands under the tree, and melts away.
    private func snowfall(amount: Int) {
        let fx = FX.host(over: panel, for: 6)                  // drawn over the tree, not clipped by its window
        var rng = Rand(UInt64(CACurrentMediaTime() * 1000) &+ UInt64(amount))
        let count = 8 + amount * 7
        let totalW = TreeGeo.tiers.reduce(0) { $0 + $1.hw }
        for _ in 0..<count {
            // pick a tier weighted by its width, then a point on its branches
            var pick = rng.range(0, totalW)
            var tier = TreeGeo.tiers[0]
            for t in TreeGeo.tiers { if pick < t.hw { tier = t; break }; pick -= t.hw }
            let py = rng.range(tier.base - 1, tier.base + tier.h * 0.55)
            let half = TreeGeo.half(tier, at: py)
            let px = TreeGeo.cx + rng.range(-half, half) * 0.95
            let start = P(px.rounded() * PX, py.rounded() * PX)

            let big = rng.unit() < 0.3
            let l = L.image(big ? Pix.dot : Pix.snow, frame: CGRect(x: 0, y: 0, width: big ? 6 : 3, height: big ? 6 : 3))
            l.position = start
            l.opacity = 0
            l.zPosition = 15

            let groundY = rng.range(4, 18) * PX
            let fall = max(30, start.y - groundY)
            let fallTime = Double(0.55 + fall / 150) * Double(rng.range(0.9, 1.3)) * (big ? 0.85 : 1)
            let drift = shakeDir * rng.range(4, 18)
            let sway = rng.range(2.5, 7)
            let phase = rng.range(0, 2 * .pi)
            let freq = rng.range(1.2, 2.4)
            let n = 12
            let path = CGMutablePath()
            for k in 0...n {
                let u = CGFloat(k) / CGFloat(n)
                let eased = u * u * 0.55 + u * 0.45          // starts slow, picks up speed
                let x = start.x + drift * u + sway * sin(phase + u * .pi * 2 * freq) * min(1, u * 3)
                let y = start.y - fall * eased
                k == 0 ? path.move(to: P(x, y)) : path.addLine(to: P(x, y))
            }
            let land = path.currentPoint
            l.position = land

            let move = CAKeyframeAnimation(keyPath: "position")
            move.path = path
            move.calculationMode = .cubicPaced
            move.duration = fallTime
            let settle = 0.5 + Double(rng.range(0, 0.6))
            let total = fallTime + settle
            let op = CAKeyframeAnimation(keyPath: "opacity")
            op.values = [0, 1, 1, 0]
            op.keyTimes = [0, NSNumber(value: 0.08 * fallTime / total), NSNumber(value: fallTime / total), 1]
            op.duration = total
            let g = CAAnimationGroup()
            g.animations = [move, op]
            g.duration = total
            g.beginTime = CACurrentMediaTime() + Double(rng.range(0, 0.45))
            g.fillMode = .backwards
            l.add(g, forKey: "snow")
            fx.addSublayer(l)
            after(total + 0.6) { l.removeFromSuperlayer() }
        }
    }

    func open(_ n: GiftNode) {
        nodes[n.gift.id] = nil
        Store.shared.removeGift(n.gift.id)
        let c = n.container
        c.removeAnimation(forKey: "wiggle")

        let shake = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        shake.values = [0, 0.12, -0.12, 0.1, -0.08, 0.05, 0]
        shake.duration = 0.32
        c.add(shake, forKey: "shake")

        let k = panel.k
        let screenFrame = CGRect(x: n.frame.minX * k, y: n.frame.minY * k, width: n.frame.width * k, height: n.frame.height * k).offsetBy(dx: panel.frame.minX, dy: panel.frame.minY)
        after(0.32) { [weak self] in
            guard let self else { return }
            L.noActions { c.zPosition = 10 }
            let lidUp = CABasicAnimation(keyPath: "position")
            let lp = n.lid.position
            lidUp.fromValue = lp
            lidUp.toValue = P(lp.x + 14, lp.y + 54)
            let lidSpin = CABasicAnimation(keyPath: "transform.rotation.z")
            lidSpin.toValue = -0.8
            let lidFade = CABasicAnimation(keyPath: "opacity")
            lidFade.fromValue = 1; lidFade.toValue = 0
            lidFade.beginTime = 0.25
            lidFade.duration = 0.35
            let g1 = CAAnimationGroup()
            g1.animations = [lidUp, lidSpin, lidFade]
            g1.duration = 0.6
            g1.timingFunction = CAMediaTimingFunction(name: .easeOut)
            g1.fillMode = .forwards
            g1.isRemovedOnCompletion = false
            n.lid.add(g1, forKey: "fly")

            let pop = CAKeyframeAnimation(keyPath: "transform.scale")
            pop.values = [1, 1.18, 0.2]
            pop.keyTimes = [0, 0.35, 1]
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1; fade.toValue = 0
            fade.beginTime = 0.15
            fade.duration = 0.3
            let g2 = CAAnimationGroup()
            g2.animations = [pop, fade]
            g2.duration = 0.45
            g2.fillMode = .forwards
            g2.isRemovedOnCompletion = false
            n.body.add(g2, forKey: "pop")

            self.burst(at: P(c.position.x, c.position.y + n.frame.height * 0.6),
                       colors: [0xff5e5e, 0xffd76a, 0x7dff9a, 0x6cb8ff, 0xff9ad5, 0xffffff],
                       sprite: Pix.confetti, count: 90, speed: 150, gravity: -320, spin: true)
            self.onOpen?(n.gift, screenFrame)
            after(1.8) { c.removeFromSuperlayer() }
        }
    }

    /// One-shot particle burst; the emitter removes itself afterwards.
    private func burst(at p: CGPoint, colors: [UInt32], sprite: CGImage, count: Int, speed: CGFloat, gravity: CGFloat, spin: Bool = false) {
        let e = CAEmitterLayer()
        e.frame = CGRect(origin: .zero, size: TreeGeo.size)
        e.emitterPosition = p
        e.emitterShape = .point
        e.zPosition = 20
        e.beginTime = CACurrentMediaTime()
        let perCell = Float(count) / Float(colors.count) / 0.1
        e.emitterCells = colors.map { hex in
            let cell = CAEmitterCell()
            cell.contents = sprite
            cell.birthRate = perCell
            cell.lifetime = 1.5
            cell.lifetimeRange = 0.4
            cell.velocity = speed
            cell.velocityRange = speed * 0.5
            cell.emissionLongitude = .pi / 2
            cell.emissionRange = .pi / 2.4
            cell.yAcceleration = gravity
            cell.scale = spin ? 3 : 2.4
            cell.scaleRange = 0.6
            cell.magnificationFilter = CALayerContentsFilter.nearest.rawValue
            cell.alphaSpeed = -0.6
            if spin { cell.spin = 4; cell.spinRange = 10 }
            cell.color = NSColor(hex: hex).cgColor
            return cell
        }
        FX.host(over: panel, for: 2.4).addSublayer(e)             // confetti can fly past the window's edges
        after(0.1) { e.birthRate = 0 }
    }

    func setCalm(_ on: Bool) {
        for l in lightLayers { l.speed = on ? 0 : 1 }
    }
}
