import AppKit

/// Santa's sleigh glides across the top of the screen, trailing sparkles, and
/// drops a present as it passes over the tree.
@MainActor
enum SantaFlyover {
    private static var active: [PetPanel] = []

    static func fly(over tree: NSWindow, drops: Int, onDrop: @escaping @MainActor (Int) -> Void) {
        let screen = tree.screen ?? NSScreen.main!
        let vf = screen.visibleFrame
        let h: CGFloat = 250 * UI.k
        let panel = PetPanel(size: CGSize(width: vf.width, height: h), scaled: false)
        panel.setFrameOrigin(P(vf.minX, vf.maxY - h))
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        let view = PetView(size: panel.frame.size, scaled: false)
        panel.contentView = view
        panel.orderFrontRegardless()
        active.append(panel)

        let W = vf.width
        let duration: CFTimeInterval = 7.5
        let path = CGMutablePath()
        let startX: CGFloat = -290 * UI.k, endX = W + 290 * UI.k
        for i in 0...60 {
            let u = CGFloat(i) / 60
            let x = startX + (endX - startX) * u
            let y = (110 + 22 * sin(u * .pi * 3) + 24 * u) * UI.k
            i == 0 ? path.move(to: P(x, y)) : path.addLine(to: P(x, y))
        }

        // sparkle trail
        let trail = CAEmitterLayer()
        trail.frame = view.bounds
        trail.emitterShape = .point
        trail.renderMode = .additive
        trail.beginTime = CACurrentMediaTime()
        let star = CAEmitterCell()
        star.contents = Pix.sparkle
        star.magnificationFilter = CALayerContentsFilter.nearest.rawValue
        star.birthRate = 70
        star.lifetime = 1.4
        star.lifetimeRange = 0.5
        star.velocity = 14
        star.velocityRange = 12
        star.emissionRange = .pi * 2
        star.yAcceleration = -28
        star.scale = 3.2
        star.scaleRange = 0.8
        star.scaleSpeed = -1.1
        star.alphaSpeed = -0.7
        star.spin = 2
        star.spinRange = 4
        star.color = NSColor(srgbRed: 1, green: 0.86, blue: 0.5, alpha: 1).cgColor
        star.greenRange = 0.1
        let dust = CAEmitterCell()
        dust.contents = Pix.dot
        dust.magnificationFilter = CALayerContentsFilter.nearest.rawValue
        dust.birthRate = 40
        dust.lifetime = 1.1
        dust.velocity = 8
        dust.emissionRange = .pi * 2
        dust.yAcceleration = -20
        dust.scale = 2.6
        dust.alphaSpeed = -0.9
        dust.color = NSColor.white.cgColor
        trail.emitterCells = [star, dust]
        let trailPath = CGMutablePath()
        trailPath.addPath(path, transform: CGAffineTransform(translationX: -215 * UI.k, y: -16 * UI.k))
        let tp = CAKeyframeAnimation(keyPath: "emitterPosition")
        tp.path = trailPath
        tp.duration = duration
        tp.calculationMode = .paced
        tp.fillMode = .forwards
        tp.isRemovedOnCompletion = false
        trail.add(tp, forKey: "move")
        view.root.addSublayer(trail)

        let sleigh = CALayer()
        sleigh.bounds = CGRect(origin: .zero, size: CGSize(width: SleighArt.size.width * 2 * UI.k, height: SleighArt.size.height * 2 * UI.k))
        sleigh.contentsScale = Art.scale
        sleigh.magnificationFilter = .nearest
        let frames = [SleighArt.frame(0), SleighArt.frame(1)]
        sleigh.contents = frames[0]
        sleigh.position = P(-400, -400)
        sleigh.shadowColor = NSColor.black.cgColor
        sleigh.shadowOpacity = 0.25
        sleigh.shadowRadius = 4
        sleigh.shadowOffset = CGSize(width: 0, height: -3)
        let gallop = CAKeyframeAnimation(keyPath: "contents")
        gallop.values = frames
        gallop.keyTimes = [0, 0.5, 1]
        gallop.calculationMode = .discrete
        gallop.duration = 0.32
        gallop.repeatCount = .infinity
        sleigh.add(gallop, forKey: "gallop")
        let move = CAKeyframeAnimation(keyPath: "position")
        move.path = path
        move.duration = duration
        move.calculationMode = .paced
        move.rotationMode = nil
        move.fillMode = .forwards
        move.isRemovedOnCompletion = false
        sleigh.add(move, forKey: "move")
        let tilt = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        tilt.values = [0.08, -0.06, 0.08, -0.06, 0.08, -0.04, 0.06]
        tilt.duration = duration
        tilt.calculationMode = .cubic
        sleigh.add(tilt, forKey: "tilt")
        view.root.addSublayer(sleigh)


        // drop gift(s) when the sleigh passes over the tree
        let treeX = tree.frame.midX - vf.minX
        let u = max(0.05, min(0.95, (treeX - startX) / (endX - startX)))
        for k in 0..<drops {
            after(duration * Double(u) - 0.25 + Double(k) * 0.45) { onDrop(k) }
        }

        after(duration - 0.4) { trail.birthRate = 0 }
        after(duration + 1.6) {
            panel.orderOut(nil)
            active.removeAll { $0 === panel }
        }
    }
}

/// Watches for the Mac going to sleep and waking, and waits until the screen is
/// unlocked so you actually see Santa's visit.
@MainActor
final class SleepWatcher {
    private var observers: [NSObjectProtocol] = []
    private var unlockTimer: Timer?
    private var pendingSeconds: Double?
    var minimumSleep: Double = 60
    let onVisit: (Double) -> Void

    init(onVisit: @escaping (Double) -> Void) {
        self.onVisit = onVisit
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Store.shared.lastSleepAt = Date() }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        })
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDeliver() }
        }
    }

    private func didWake() {
        guard let start = Store.shared.lastSleepAt else { return }
        Store.shared.lastSleepAt = nil
        let slept = Date().timeIntervalSince(start)
        guard slept >= minimumSleep else { return }
        pendingSeconds = slept
        unlockTimer?.invalidate()
        let t = Timer(timeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.checkDeliver() }
        }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        unlockTimer = t
    }

    private func checkDeliver() {
        guard let s = pendingSeconds, !SleepWatcher.screenLocked else { return }
        pendingSeconds = nil
        unlockTimer?.invalidate()
        unlockTimer = nil
        after(1.8) { [weak self] in self?.onVisit(s) }
    }

    static var screenLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? ((d["CGSSessionScreenIsLocked"] as? Int) == 1)
    }
}
