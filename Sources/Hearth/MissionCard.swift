import AppKit

/// The card a Secret Santa gift opens into. A mission: who you're Secret Santa for, their wish, what they like, and
/// where to look. The reveal (exchange day): who your own Secret Santa was. A note from your Santa, postmarked from
/// the North Pole. And the letter you write to your giftee.
@MainActor
final class MissionCard {
    static var current: MissionCard?
    let panel: NSPanel
    private var monitors: [Any] = []

    static func show(circle: SantaCircle, mission: SantaMission, total: Int, near anchor: CGRect, level: NSWindow.Level) {
        show(MissionCardView(circle: circle, mission: mission, total: total), near: anchor, level: level)
    }

    static func showReveal(_ reveal: SantaCircleMissions, near anchor: CGRect, level: NSWindow.Level) {
        show(RevealCardView(reveal: reveal), near: anchor, level: level)
    }

    static func showNote(_ cm: SantaCircleMissions, _ note: SantaNote, near anchor: CGRect, level: NSWindow.Level) {
        show(NoteCardView(cm, note), near: anchor, level: level)
    }

    static func showWriter(circle: SantaCircle, mission: SantaMission, near anchor: CGRect, level: NSWindow.Level) {
        show(WriteCardView(circle: circle, mission: mission), near: anchor, level: level)
    }

    private static func show(_ view: SantaCardView, near anchor: CGRect, level: NSWindow.Level) {
        current?.dismiss()
        let c = MissionCard(view: view)
        current = c
        c.present(near: anchor, level: level)
    }

    private init(view: SantaCardView) {
        panel = view.wantsKeyboard ? TypingPanel(size: view.frame.size) : PetPanel(size: view.frame.size, scaled: false)
        panel.hasShadow = true
        panel.ignoresMouseEvents = false
        panel.contentView = view
        view.onClose = { [weak self] in self?.dismiss() }
    }

    private func present(near a: CGRect, level: NSWindow.Level) {
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(a) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        var o = P(a.midX - size.width / 2, a.maxY + 60)
        if o.y + size.height > vf.maxY - 8 { o = P(a.minX - size.width - 30, a.minY + 20) }
        if o.x < vf.minX + 8 { o.x = a.maxX + 30 }
        o.x = min(max(o.x, vf.minX + 8), vf.maxX - size.width - 8)
        o.y = min(max(o.y, vf.minY + 8), vf.maxY - size.height - 8)
        panel.setFrameOrigin(o)
        panel.level = level
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        if let layer = panel.contentView?.layer {
            layer.anchorPoint = P(0.5, 0)
            layer.position = P(size.width / 2, 0)
            let s = CASpringAnimation(keyPath: "transform.scale")
            s.fromValue = 0.55; s.toValue = 1; s.damping = 11; s.stiffness = 170; s.mass = 0.9
            s.duration = s.settlingDuration
            layer.add(s, forKey: "in")
        }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        if panel is TypingPanel { panel.makeKey() }
        (panel.contentView as? SantaCardView)?.didAppear()
        after(0.15) { [weak self] in                         // click anywhere else to close (not while writing)
            guard let self, (self.panel.contentView as? SantaCardView)?.closesOnClickOutside != false else { return }
            if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
                MainActor.assumeIsolated { MissionCard.current?.dismiss() }
            }) { self.monitors.append(g) }
            if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown], handler: { e in
                MainActor.assumeIsolated { if let c = MissionCard.current, e.window !== c.panel { c.dismiss() } }
                return e
            }) { self.monitors.append(l) }
        }
    }

    func dismiss() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if MissionCard.current === self { MissionCard.current = nil }
        let p = panel
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 },
                                            completionHandler: { MainActor.assumeIsolated { p.orderOut(nil) } })
    }
}

/// Paper that a Secret Santa gift opens into.
class SantaCardView: NSView {
    var onClose: (() -> Void)?
    /// Called once the card is on screen.
    func didAppear() {}
    /// A card you type into gets a window that can take the keyboard.
    var wantsKeyboard: Bool { false }
    var closesOnClickOutside: Bool { true }
}

/// Like the other floating cards, but it can take typing (without bringing Hearth to the front).
final class TypingPanel: NSPanel {
    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .aqua)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class MissionCardView: SantaCardView {
    private let pad: CGFloat = 22
    private let ink = NSColor(hex: 0x3b2a20), muted = NSColor(hex: 0x8b7563), red = NSColor(hex: 0x8e1a22)
    private var links: [URL] = []
    static let width: CGFloat = 380

    init(circle: SantaCircle, mission: SantaMission, total: Int) {
        let W = MissionCardView.width, inner = W - pad * 2
        let g = mission.giftee
        let para = NSMutableParagraphStyle(); para.lineHeightMultiple = 1.1

        let wishText: String
        if let w = g.wish, !w.isEmpty { wishText = "“\(w)”" }
        else if g.wish_waiting == true { wishText = "Their wish is still with the elves. It'll be here at the next sync." }
        else { wishText = "No wish yet. Safe bets within the budget: something cozy, a good snack box, a plant, or a nice notebook." }
        let wishAttr = NSAttributedString(string: wishText, attributes: [
            .font: QuoteCard.serif(g.wish?.isEmpty == false ? 19 : 15, italic: true), .foregroundColor: ink, .paragraphStyle: para,
        ])
        let wishH = ceil(wishAttr.boundingRect(with: CGSize(width: inner, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4

        var chips: [String] = []
        if !g.likes.isEmpty { chips.append("✓ Loves \(g.likes.joined(separator: ", "))") }
        if !g.dislikes.isEmpty { chips.append("✕ Not \(g.dislikes.joined(separator: ", "))") }
        let chipAttr = NSAttributedString(string: chips.joined(separator: "     "), attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor(hex: 0x5a4636), .paragraphStyle: para,
        ])
        let chipH: CGFloat = chips.isEmpty ? 0 : ceil(chipAttr.boundingRect(with: CGSize(width: inner, height: 200), options: [.usesLineFragmentOrigin]).height) + 10

        var buttons: [(String, String, URL)] = []
        if let s = g.wishlist_url, let u = URL(string: s), u.scheme == "https" { buttons.append(("Their wishlist", "gift", u)) }
        if let h = g.linkedin, let u = URL(string: "https://www.linkedin.com/in/\(h)") { buttons.append(("LinkedIn", "person.crop.square", u)) }
        if let h = g.x, let u = URL(string: "https://x.com/\(h)") { buttons.append(("X", "at", u)) }
        if let h = g.instagram, let u = URL(string: "https://www.instagram.com/\(h)") { buttons.append(("Instagram", "camera", u)) }
        let linksH: CGFloat = buttons.isEmpty ? 0 : 32

        let H: CGFloat = 18 + 36 + 16 + 18 + 46 + 8 + wishH + chipH + linksH + 14 + 1 + 34
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        layer?.backgroundColor = .clear

        // header: the mission gift, which circle, when, how much
        var y = H - 18 - 36
        let icon = NSImageView(frame: CGRect(x: pad - 2, y: y, width: 36, height: 36))
        let gimg = Pix.upscale(GiftArt.full(GiftArt.missionLook), 6)
        icon.image = NSImage(cgImage: gimg, size: NSSize(width: gimg.width, height: gimg.height))
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        let tag = (total > 1 ? "MISSION \(mission.loop) OF \(total) · " : "YOUR MISSION · ") + circle.name.uppercased()
        label(tag, NSFont.systemFont(ofSize: 10.5, weight: .bold), red, x: pad + 44, y: y + 19, w: inner - 64, kern: 1.3)
        var meta = ["Exchange \(SantaFormat.day(circle.exchange_at, zone: circle.timezone))"]
        if let m = SantaFormat.money(circle.budget_amount, circle.budget_currency) { meta.append("Budget \(m)") }
        label(meta.joined(separator: " · "), NSFont.systemFont(ofSize: 11.5), muted, x: pad + 44, y: y + 2, w: inner - 44)
        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = muted
        close.frame = CGRect(x: W - pad - 14, y: H - 18 - 16, width: 18, height: 18)
        addSubview(close)

        // who
        y -= 16 + 18
        label("You’re Secret Santa for", NSFont.systemFont(ofSize: 13.5, weight: .medium), muted, x: pad, y: y, w: inner)
        y -= 46
        label(g.name, QuoteCard.serif(36, weight: .bold), red, x: pad - 1, y: y, w: inner, h: 44)

        // their wish
        y -= 8 + wishH
        let wish = NSTextField(wrappingLabelWithString: "")
        wish.attributedStringValue = wishAttr
        wish.frame = CGRect(x: pad - 2, y: y, width: inner + 4, height: wishH)
        wish.isSelectable = true
        addSubview(wish)
        if chipH > 0 {
            y -= chipH
            let c = NSTextField(wrappingLabelWithString: "")
            c.attributedStringValue = chipAttr
            c.frame = CGRect(x: pad - 2, y: y, width: inner + 4, height: chipH - 6)
            addSubview(c)
        }
        // where to look for ideas
        if linksH > 0 {
            y -= linksH
            var x = pad - 6
            for (i, (title, symbol, url)) in buttons.enumerated() {
                links.append(url)
                let b = FirstMouseButton(title: " " + title, target: self, action: #selector(linkTapped(_:)))
                b.tag = i
                b.isBordered = false
                b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
                b.imagePosition = .imageLeading
                b.contentTintColor = NSColor(hex: 0x7a4a2c)
                b.attributedTitle = NSAttributedString(string: " " + title, attributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor(hex: 0x7a4a2c)])
                b.sizeToFit()
                b.frame = CGRect(x: x, y: y + 4, width: b.frame.width + 6, height: 24)
                addSubview(b)
                x += b.frame.width + 8
            }
        }
        label("Only you know who you’re gifting. Shh.", NSFont.systemFont(ofSize: 11.5), muted, x: pad, y: 12, w: inner)
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    private func label(_ s: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat = 16, kern: CGFloat = 0) -> NSTextField {
        let t = NSTextField(labelWithAttributedString: NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern]))
        t.lineBreakMode = .byTruncatingTail
        t.frame = CGRect(x: x, y: y, width: w, height: h)
        addSubview(t)
        return t
    }

    @objc private func closeTapped() { onClose?() }
    @objc private func linkTapped(_ b: NSButton) { if b.tag < links.count { NSWorkspace.shared.open(links[b.tag]) } }

    override func draw(_ dirtyRect: NSRect) { CardView.paper(bounds, rarity: .legendary, pad: pad, dividerY: 36) }
}

/// Exchange day: who your own Secret Santa was (by name, or a mystery), with a burst of pixel confetti.
final class RevealCardView: SantaCardView {
    private let pad: CGFloat = 22
    private let muted = NSColor(hex: 0x8b7563), red = NSColor(hex: 0x8e1a22), green = NSColor(hex: 0x2E7D46)
    static let width: CGFloat = 380

    init(reveal cm: SantaCircleMissions) {
        let W = RevealCardView.width, inner = W - pad * 2
        let santas = cm.santas ?? []
        let names = cm.santaNames
        let hidden = santas.count - names.count
        let plural = santas.count > 1
        let para = NSMutableParagraphStyle(); para.lineHeightMultiple = 1.05

        let lead = names.isEmpty ? (plural ? "Your Secret Santas" : "Your Secret Santa")
                                 : (names.count > 1 ? "Your Secret Santas were…" : "Your Secret Santa was…")
        let bigAttr = NSAttributedString(string: names.isEmpty ? (plural ? "stay a mystery ✨" : "stays a mystery ✨") : SecretSanta.together(names) + "!",
                                         attributes: [.font: QuoteCard.serif(names.isEmpty ? 28 : 36, weight: .bold),
                                                      .foregroundColor: names.isEmpty ? muted : green, .paragraphStyle: para])
        let bigH = ceil(bigAttr.boundingRect(with: CGSize(width: inner, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 6

        var lines: [String] = []
        if !names.isEmpty && hidden > 0 { lines.append(hidden == 1 ? "…and one more who stays a mystery ✨" : "…and \(hidden) more who stay a mystery ✨") }
        if !names.isEmpty { lines.append(names.count > 1 ? "Go say thank you! 🎁" : "Go say thank you to \(names[0])! 🎁") }
        else if cm.chose_mystery == true { lines.append("You chose to keep it a mystery in this circle.") }
        let linesAttr = NSAttributedString(string: lines.joined(separator: "\n"), attributes: [
            .font: QuoteCard.serif(17, italic: true), .foregroundColor: NSColor(hex: 0x3b2a20), .paragraphStyle: para,
        ])
        let linesH: CGFloat = lines.isEmpty ? 0 : ceil(linesAttr.boundingRect(with: CGSize(width: inner, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 6

        let H: CGFloat = 18 + 36 + 16 + 18 + bigH + 6 + linesH + 14 + 1 + 34
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        layer?.backgroundColor = .clear

        // header: the gold gift, which circle, when
        var y = H - 18 - 36
        let icon = NSImageView(frame: CGRect(x: pad - 2, y: y, width: 36, height: 36))
        let gimg = Pix.upscale(GiftArt.full(GiftArt.revealLook), 6)
        icon.image = NSImage(cgImage: gimg, size: NSSize(width: gimg.width, height: gimg.height))
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)
        label("THE REVEAL · " + cm.circle.name.uppercased(), NSFont.systemFont(ofSize: 10.5, weight: .bold), red, x: pad + 44, y: y + 19, w: inner - 64, kern: 1.3)
        label("Exchange day · \(SantaFormat.day(cm.circle.revealed_at ?? cm.circle.exchange_at, zone: cm.circle.timezone))",
              NSFont.systemFont(ofSize: 11.5), muted, x: pad + 44, y: y + 2, w: inner - 44)
        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = muted
        close.frame = CGRect(x: W - pad - 14, y: H - 18 - 16, width: 18, height: 18)
        addSubview(close)

        // who
        y -= 16 + 18
        label(lead, NSFont.systemFont(ofSize: 13.5, weight: .medium), muted, x: pad, y: y, w: inner)
        y -= bigH
        let big = NSTextField(wrappingLabelWithString: "")
        big.attributedStringValue = bigAttr
        big.frame = CGRect(x: pad - 2, y: y, width: inner + 4, height: bigH)
        addSubview(big)
        if linesH > 0 {
            y -= 6 + linesH
            let t = NSTextField(wrappingLabelWithString: "")
            t.attributedStringValue = linesAttr
            t.frame = CGRect(x: pad - 2, y: y, width: inner + 4, height: linesH)
            addSubview(t)
        }
        label("Only you see who your own Santa was.", NSFont.systemFont(ofSize: 11.5), muted, x: pad, y: 12, w: inner)
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    private func label(_ s: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat = 16, kern: CGFloat = 0) -> NSTextField {
        let t = NSTextField(labelWithAttributedString: NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern]))
        t.lineBreakMode = .byTruncatingTail
        t.frame = CGRect(x: x, y: y, width: w, height: h)
        addSubview(t)
        return t
    }

    @objc private func closeTapped() { onClose?() }

    override func draw(_ dirtyRect: NSRect) { CardView.paper(bounds, rarity: .legendary, pad: pad, dividerY: 36) }

    /// Pixel confetti: square bits that fall in steps and fade, like the rest of the art.
    override func didAppear() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let root = layer else { return }
        let colors: [UInt32] = [0xFFD84A, 0xE5383B, 0x3FA05A, 0x7EC8FF, 0xFFFFFF, 0xFF9A2E]
        let W = bounds.width, H = bounds.height
        var bits: [CALayer] = []
        for i in 0..<34 {
            let bit = CALayer()
            let s: CGFloat = [4, 6, 6, 8][i % 4]
            bit.backgroundColor = NSColor(hex: colors[i % colors.count]).cgColor
            bit.bounds = CGRect(x: 0, y: 0, width: s, height: s)
            bit.opacity = 0
            let x0 = CGFloat.random(in: 12...(W - 12)), drift = CGFloat.random(in: -60...60), fall = CGFloat.random(in: 110...min(260, H - 20))
            let steps = 14
            let path = CAKeyframeAnimation(keyPath: "position")
            path.values = (0...steps).map { k -> NSValue in
                let t = CGFloat(k) / CGFloat(steps)
                return NSValue(point: NSPoint(x: (x0 + drift * t).rounded(), y: (H - 10 - fall * t * t).rounded()))
            }
            path.calculationMode = .discrete
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [1, 1, 0]
            fade.keyTimes = [0, 0.75, 1]
            let spin = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            spin.values = [0, CGFloat.pi / 2, CGFloat.pi]
            spin.calculationMode = .discrete
            let g = CAAnimationGroup()
            g.animations = [path, fade, spin]
            g.duration = 1.7
            g.beginTime = CACurrentMediaTime() + Double.random(in: 0...0.35)
            g.fillMode = .backwards
            bit.position = NSPoint(x: x0, y: H - 10)
            bit.add(g, forKey: "confetti")
            root.addSublayer(bit)
            bits.append(bit)
        }
        let done = bits
        after(2.4) { done.forEach { $0.removeFromSuperlayer() } }
    }
}

// ───────── notes: shared drawing ─────────

enum Letter {
    static let ink = NSColor(hex: 0x3b2a20), muted = NSColor(hex: 0x8b7563), red = NSColor(hex: 0x8e1a22)
    static let rule = NSColor(hex: 0x8b7563).withAlphaComponent(0.3)
    static let lineH: CGFloat = 30

    /// Writing paper: the card's paper with an airmail edge (red, white, green) instead of the plain candy band.
    static func paper(_ bounds: CGRect, pad: CGFloat, dividerY: CGFloat, rarity: Rarity = .common) {
        CardView.paper(bounds, rarity: rarity, pad: pad, dividerY: dividerY)
        NSGraphicsContext.current?.saveGraphicsState()
        NSBezierPath.rrect(bounds.insetBy(dx: 0.5, dy: 0.5), 16).addClip()
        let band = CGRect(x: 0, y: bounds.height - 7, width: bounds.width, height: 7)
        NSColor(hex: 0xfffdf7).setFill(); NSBezierPath(rect: band).fill()
        var k = 0
        for x in stride(from: CGFloat(-16), to: bounds.width + 16, by: 10) {
            (k % 2 == 0 ? NSColor(hex: 0xc8323b) : NSColor(hex: 0x3fa05a)).setFill()
            NSBezierPath.poly([P(x, band.minY), P(x + 6, band.minY), P(x + 13, band.maxY), P(x + 7, band.maxY)]).fill()
            k += 1
        }
        NSGraphicsContext.current?.restoreGraphicsState()
    }

    /// Faint ruled lines under the writing: just below each line's baseline. `top` is where the text starts.
    static func rules(top: CGFloat, x: CGFloat, width: CGFloat, lines: Int) {
        rule.setFill()
        for k in 1...max(1, lines) {
            NSBezierPath(rect: CGRect(x: x, y: top - CGFloat(k) * lineH + 2, width: width, height: 1)).fill()
        }
    }

    /// A North Pole postmark: two rings, the words around them, the day and hour in the middle.
    static func postmark(center c: CGPoint, radius R: CGFloat, day: String, hour: String, angle: CGFloat,
                         words ring: String = "NORTH POLE ✶ SLEIGH POST ✶ HEARTH ✶ ") {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: angle)
        let ink = NSColor(hex: 0xa8242a).withAlphaComponent(0.78)
        ink.setStroke()
        let outer = NSBezierPath(ovalIn: CGRect(x: -R, y: -R, width: 2 * R, height: 2 * R)); outer.lineWidth = 2.2; outer.stroke()
        let r2 = R * 0.68
        let inner = NSBezierPath(ovalIn: CGRect(x: -r2, y: -r2, width: 2 * r2, height: 2 * r2)); inner.lineWidth = 1.3; inner.stroke()
        // the ring of words, one letter at a time, starting at the left and running over the top
        let words = Array(ring)
        let font = NSFont.systemFont(ofSize: R * 0.2, weight: .heavy)
        let rr = R * 0.84
        for (i, ch) in words.enumerated() {
            let a = CGFloat.pi - CGFloat(i) / CGFloat(words.count) * 2 * .pi     // clockwise from 9 o'clock
            let str = NSAttributedString(string: String(ch), attributes: [.font: font, .foregroundColor: ink])
            let sz = str.size()
            ctx.saveGState()
            ctx.translateBy(x: rr * cos(a), y: rr * sin(a))
            ctx.rotate(by: a - .pi / 2)
            str.draw(at: P(-sz.width / 2, -sz.height / 2))
            ctx.restoreGState()
        }
        let d = NSAttributedString(string: day, attributes: [.font: NSFont.systemFont(ofSize: R * 0.34, weight: .black), .foregroundColor: ink])
        let ds = d.size()
        d.draw(at: P(-ds.width / 2, -ds.height / 2 + R * 0.08))
        let h = NSAttributedString(string: hour, attributes: [.font: NSFont.systemFont(ofSize: R * 0.19, weight: .bold), .foregroundColor: ink, .kern: 0.8])
        let hs = h.size()
        h.draw(at: P(-hs.width / 2, -R * 0.42))
        ctx.restoreGState()
    }

    static func day(_ iso: String, zone: String) -> String {
        guard let d = SantaFormat.date(iso) else { return "" }
        return day(d, zone: TimeZone(identifier: zone) ?? .current)
    }
    static func hour(_ iso: String, zone: String) -> String {
        guard let d = SantaFormat.date(iso) else { return "" }
        return hour(d, zone: TimeZone(identifier: zone) ?? .current)
    }
    static func day(_ d: Date, zone: TimeZone = .current) -> String {
        let f = DateFormatter(); f.dateFormat = "d MMM"; f.timeZone = zone
        return f.string(from: d).uppercased()
    }
    static func hour(_ d: Date, zone: TimeZone = .current) -> String {
        let f = DateFormatter(); f.dateFormat = "h a"; f.timeZone = zone
        f.amSymbol = "AM"; f.pmSymbol = "PM"
        return f.string(from: d)
    }
    static var writingStyle: NSParagraphStyle {
        let p = NSMutableParagraphStyle(); p.minimumLineHeight = lineH; p.maximumLineHeight = lineH
        return p
    }
}

/// A link-style button for the bottom of a card.
@MainActor func cardLink(_ title: String, target: AnyObject, action: Selector, color: NSColor = Letter.muted) -> NSButton {
    let b = FirstMouseButton(title: title, target: target, action: action)
    b.isBordered = false
    b.attributedTitle = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color, .underlineStyle: NSUnderlineStyle.single.rawValue,
    ])
    b.sizeToFit()
    return b
}

// ───────── a note from your Secret Santa ─────────

final class NoteCardView: SantaCardView {
    private let pad: CGFloat = 22
    static let width: CGFloat = 400
    private let cm: SantaCircleMissions, note: SantaNote
    private var textTop: CGFloat = 0, lines = 2
    private let stampR: CGFloat = 40

    init(_ cm: SantaCircleMissions, _ note: SantaNote) {
        self.cm = cm; self.note = note
        let W = NoteCardView.width, inner = W - pad * 2
        let textW = inner - stampR * 2 + 6                  // the postmark keeps the top-right corner
        let body = NSAttributedString(string: note.body, attributes: [
            .font: QuoteCard.serif(20, italic: true), .foregroundColor: Letter.ink, .paragraphStyle: Letter.writingStyle,
        ])
        let lines = max(2, Int(ceil(body.boundingRect(with: CGSize(width: textW, height: 2000), options: [.usesLineFragmentOrigin]).height / Letter.lineH)))
        self.lines = lines
        let bodyH = CGFloat(lines) * Letter.lineH
        let H: CGFloat = 20 + 34 + 12 + bodyH + 8 + 20 + 14 + 1 + 34
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        layer?.backgroundColor = .clear

        var y = H - 20 - 16
        let from = cm.circle.gifts > 1 && cm.santas?.first(where: { $0.loop == note.loop })?.name == nil ? "FROM SECRET SANTA #\(note.loop)" : "FROM YOUR SECRET SANTA"
        label(from, NSFont.systemFont(ofSize: 10.5, weight: .bold), Letter.red, x: pad, y: y, w: textW, kern: 1.3)
        y -= 18
        label("\(cm.circle.name) · came by sleigh \(SantaFormat.day(note.at, zone: cm.circle.timezone))", NSFont.systemFont(ofSize: 11.5), Letter.muted, x: pad, y: y, w: textW)

        y -= 12 + bodyH
        textTop = y + bodyH
        let t = NSTextField(wrappingLabelWithString: "")
        t.attributedStringValue = body
        t.isSelectable = true
        t.frame = CGRect(x: pad - 2, y: y, width: textW + 4, height: bodyH)
        addSubview(t)
        y -= 8 + 20
        let right = NSMutableParagraphStyle(); right.alignment = .right
        let sign = NSTextField(labelWithAttributedString: NSAttributedString(string: "— " + cm.signature(loop: note.loop), attributes: [
            .font: QuoteCard.serif(15, italic: true), .foregroundColor: Letter.muted, .paragraphStyle: right,
        ]))
        sign.frame = CGRect(x: pad, y: y, width: inner, height: 20)
        addSubview(sign)

        if cm.isBeforeExchange {
            let off = cardLink("Turn off notes from this Santa", target: self, action: #selector(muteTapped))
            off.frame.origin = P(pad - 4, 9)
            addSubview(off)
        } else {
            label("Only you can read this.", NSFont.systemFont(ofSize: 11.5), Letter.muted, x: pad, y: 12, w: inner)
        }
        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = Letter.muted
        close.frame = CGRect(x: W - pad - 14, y: 12, width: 18, height: 18)
        addSubview(close)
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    private func label(_ s: String, _ font: NSFont, _ color: NSColor, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat = 16, kern: CGFloat = 0) -> NSTextField {
        let t = NSTextField(labelWithAttributedString: NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern]))
        t.lineBreakMode = .byTruncatingTail
        t.frame = CGRect(x: x, y: y, width: w, height: h)
        addSubview(t)
        return t
    }

    @objc private func closeTapped() { onClose?() }
    @objc private func muteTapped() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Turn off notes from this Santa?"
        a.informativeText = "They’ll see that notes are off. On exchange day they stay a mystery. You can turn notes back on from the Secret Santa menu."
        a.addButton(withTitle: "Turn Off")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let (circle, loop) = (cm.circle.id, note.loop)
        Task { @MainActor in
            do {
                try await SecretSanta.shared.muteNotes(circle: circle, loop: loop, muted: true)
                self.onClose?()
            } catch let e as SantaError {
                let b = NSAlert(); b.messageText = "Couldn’t turn notes off"; b.informativeText = e.message; b.runModal()
            } catch {}
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Letter.paper(bounds, pad: pad, dividerY: 36)
        Letter.rules(top: textTop, x: pad, width: bounds.width - 2 * pad, lines: lines)
        Letter.postmark(center: P(bounds.width - pad - stampR + 8, bounds.height - 22 - stampR + 10), radius: stampR,
                        day: Letter.day(note.at, zone: cm.circle.timezone), hour: Letter.hour(note.at, zone: cm.circle.timezone), angle: -0.2)
    }
}

// ───────── writing to your giftee ─────────

final class WriteCardView: SantaCardView, NSTextViewDelegate {
    private let pad: CGFloat = 22
    static let width: CGFloat = 400
    static let max = 150
    private let circle: SantaCircle, mission: SantaMission
    private let text = NSTextView()
    private let placeholder = NSTextField(labelWithString: "Something kind, a hint, or a terrible joke…")
    private let left = NSTextField(labelWithString: "")
    private let status = NSTextField(wrappingLabelWithString: "")
    private var send: NSButton!
    private var textTop: CGFloat = 0
    private static let lines = 4
    override var wantsKeyboard: Bool { true }
    override var closesOnClickOutside: Bool { false }

    init(circle: SantaCircle, mission: SantaMission) {
        self.circle = circle; self.mission = mission
        let W = WriteCardView.width, inner = W - pad * 2
        let bodyH = CGFloat(WriteCardView.lines) * Letter.lineH
        let H: CGFloat = 20 + 30 + 10 + bodyH + 12 + 34 + 12 + 1 + 34
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        layer?.backgroundColor = .clear

        // header: who it's for, and a stamp in the corner
        var y = H - 20 - 22
        let to = NSMutableAttributedString(string: "To ", attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: Letter.muted])
        to.append(NSAttributedString(string: mission.giftee.name, attributes: [.font: NSFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: Letter.ink]))
        let toL = NSTextField(labelWithAttributedString: to)
        toL.frame = CGRect(x: pad, y: y, width: inner - 60, height: 20)
        addSubview(toL)
        let st = NSImageView(frame: CGRect(x: W - pad - 36, y: H - 20 - 40, width: 33, height: 36))
        let simg = Pix.upscale(NoteArt.stamp(), 6)
        st.image = NSImage(cgImage: simg, size: NSSize(width: simg.width, height: simg.height))
        st.imageScaling = .scaleProportionallyUpOrDown
        st.frameCenterRotation = -5
        addSubview(st)

        // the writing, on ruled lines
        y -= 10 + bodyH
        textTop = y + bodyH
        text.frame = CGRect(x: pad - 4, y: y, width: inner + 6, height: bodyH)
        text.isVerticallyResizable = false             // a fixed sheet: the writing starts on the first line
        text.drawsBackground = false
        text.isRichText = false
        text.font = QuoteCard.serif(20, italic: true)
        text.textColor = Letter.ink
        text.insertionPointColor = NSColor(hex: 0xc8323b)
        text.defaultParagraphStyle = Letter.writingStyle
        text.typingAttributes = [.font: QuoteCard.serif(20, italic: true), .foregroundColor: Letter.ink, .paragraphStyle: Letter.writingStyle]
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 4
        text.isHorizontallyResizable = false
        text.allowsUndo = true
        text.delegate = self
        text.string = mission.note_today?.body ?? ""
        addSubview(text)
        placeholder.font = QuoteCard.serif(17, italic: true)
        placeholder.textColor = NSColor(hex: 0xb9a58e)
        placeholder.frame = CGRect(x: pad, y: y + bodyH - Letter.lineH + 4, width: inner, height: 24)
        addSubview(placeholder)

        // counter and Send
        y -= 12 + 34
        left.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        left.textColor = Letter.muted
        left.frame = CGRect(x: pad, y: y + 9, width: 120, height: 16)
        addSubview(left)
        send = SleighButton(title: mission.note_today == nil ? "Send by Sleigh" : "Send Changes", target: self, action: #selector(sendTapped))
        send.frame = CGRect(x: W - pad - 150, y: y, width: 150, height: 34)
        addSubview(send)

        status.font = NSFont.systemFont(ofSize: 11.5)
        status.textColor = Letter.muted
        status.stringValue = mission.note_today != nil
            ? "Today’s note is in the sleigh. Changes are fine until it arrives tomorrow morning."
            : "One note a day. It arrives tomorrow morning, and never says it’s from you."
        status.frame = CGRect(x: pad, y: 6, width: inner - 26, height: 28)
        addSubview(status)
        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = Letter.muted
        close.frame = CGRect(x: W - pad - 14, y: 12, width: 18, height: 18)
        addSubview(close)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func didAppear() { window?.makeFirstResponder(text); text.setSelectedRange(NSRange(location: text.string.count, length: 0)) }

    /// Counted the way the server counts (characters as code points), so what fits here fits there.
    private static func length(_ s: String) -> Int { s.unicodeScalars.count }

    private func refresh() {
        let n = WriteCardView.max - WriteCardView.length(text.string)
        left.stringValue = "\(n) left"
        left.textColor = n <= 15 ? Letter.red : Letter.muted
        placeholder.isHidden = !text.string.isEmpty
        send.isEnabled = !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    func textDidChange(_ notification: Notification) { refresh() }
    func textView(_ v: NSTextView, shouldChangeTextIn range: NSRange, replacementString s: String?) -> Bool {
        guard let s else { return true }
        if s == "\n" || s == "\r" { sendTapped(); return false }     // Return sends
        // pasted text: line breaks become spaces, and it's cut to what still fits
        let flat = s.components(separatedBy: .newlines).joined(separator: " ")
        let rest = (v.string as NSString).replacingCharacters(in: range, with: "")
        let room = WriteCardView.max - WriteCardView.length(rest)
        if flat == s && WriteCardView.length(s) <= room { return true }
        var fit = ""
        for ch in flat where WriteCardView.length(fit + String(ch)) <= room { fit.append(ch) }
        if !fit.isEmpty || !s.isEmpty { v.insertText(fit, replacementRange: range) }
        return false
    }
    override func cancelOperation(_ sender: Any?) { onClose?() }    // Esc closes

    @objc private func closeTapped() { onClose?() }
    @objc private func sendTapped() {
        let body = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, send.isEnabled else { return }
        send.isEnabled = false
        let (c, m) = (circle, mission)
        Task { @MainActor in
            do {
                let t = try await SecretSanta.shared.sendNote(circle: c.id, loop: m.loop, body: body)
                let when = SantaFormat.day(t.deliver_at, zone: c.timezone)
                Toast.show("In the sleigh ✉️ It reaches \(m.giftee.name) on \(when) morning.", icon: nil,
                           near: self.window?.frame ?? .zero, level: self.window?.level ?? .floating)
                self.onClose?()
            } catch let e as SantaError {
                self.status.stringValue = e.message
                self.status.textColor = Letter.red
                self.send.isEnabled = true
            } catch {
                self.status.stringValue = SantaError.offline.message
                self.status.textColor = Letter.red
                self.send.isEnabled = true
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        Letter.paper(bounds, pad: pad, dividerY: 36)
        Letter.rules(top: textTop, x: pad, width: bounds.width - 2 * pad, lines: WriteCardView.lines)
    }
}

/// The card's button: a red pixel-edged button like the website's.
final class SleighButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    convenience init(title: String, target: AnyObject, action: Selector) {
        self.init(frame: .zero)
        self.title = title; self.target = target; self.action = action
        isBordered = false
    }
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 3, dy: 3)
        let down = isHighlighted
        NSColor(hex: 0x3b2a20).setFill(); NSBezierPath(rect: r.insetBy(dx: -3, dy: 0)).fill(); NSBezierPath(rect: r.insetBy(dx: 0, dy: -3)).fill()
        (isEnabled ? NSColor(hex: 0xe5383b) : NSColor(hex: 0xd9a19a)).setFill(); NSBezierPath(rect: r).fill()
        if !down { NSColor(hex: 0xa8242a).setFill(); NSBezierPath(rect: CGRect(x: r.minX, y: r.minY, width: r.width, height: 3)).fill() }
        let t = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: NSColor(hex: 0xfff8ec)])
        let ts = t.size()
        t.draw(at: P(r.midX - ts.width / 2, r.midY - ts.height / 2 + (down ? -1 : 1)))
    }
}
