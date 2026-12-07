import AppKit

/// The card a mission gift opens into: who you're Secret Santa for, their wish, what they like, and where to look.
@MainActor
final class MissionCard {
    static var current: MissionCard?
    let panel: PetPanel
    private var monitors: [Any] = []

    static func show(circle: SantaCircle, mission: SantaMission, total: Int, near anchor: CGRect, level: NSWindow.Level) {
        current?.dismiss()
        let c = MissionCard(circle: circle, mission: mission, total: total)
        current = c
        c.present(near: anchor, level: level)
    }

    init(circle: SantaCircle, mission: SantaMission, total: Int) {
        let view = MissionCardView(circle: circle, mission: mission, total: total)
        panel = PetPanel(size: view.frame.size, scaled: false)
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
        after(0.15) { [weak self] in                         // click anywhere else to close
            guard let self else { return }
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

final class MissionCardView: NSView {
    var onClose: (() -> Void)?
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
        let gimg = Pix.upscale(GiftArt.full(GiftLook(wrap: 0xC8202E, ribbon: 0xFFD84A, pattern: 3, wp: 16, hp: 12)), 6)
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
