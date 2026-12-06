import AppKit

/// The little paper card that pops out of an opened gift.
@MainActor
final class QuoteCard {
    static var current: QuoteCard?

    let panel: PetPanel
    private let note: Note
    private let gift: Gift
    private var monitors: [Any] = []
    private var closeTimer: Timer?
    private weak var copyButton: NSButton?

    static let width: CGFloat = 320

    static func show(note: Note, gift: Gift, near anchor: CGRect, level: NSWindow.Level) {
        current?.dismiss()
        let c = QuoteCard(note: note, gift: gift)
        current = c
        c.present(near: anchor, level: level)
    }

    static func serif(_ size: CGFloat, italic: Bool = false, weight: NSFont.Weight = .regular) -> NSFont {
        var d = NSFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.serif) ?? NSFont.systemFont(ofSize: size).fontDescriptor
        if italic { d = d.withSymbolicTraits(.italic) }
        return NSFont(descriptor: d, size: size) ?? NSFont.systemFont(ofSize: size)
    }

    init(note: Note, gift: Gift) {
        self.note = note
        self.gift = gift
        let view: NSView & GiftCardContent = note.sender.map { SenderCardView(note: note, gift: gift, sender: $0) } ?? CardView(note: note, gift: gift)
        panel = PetPanel(size: view.frame.size, scaled: false)
        panel.hasShadow = true
        panel.ignoresMouseEvents = false
        panel.contentView = view
        view.onClose = { [weak self] in self?.dismiss() }
        view.onCopy = { [weak self] in self?.copyCard() }
        view.onSave = { [weak self] in self?.saveCard() }
        copyButton = view.copyButton
    }

    private func present(near a: CGRect, level: NSWindow.Level) {
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(a) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        var o = P(a.midX - size.width / 2, a.maxY + 70)
        if o.y + size.height > vf.maxY - 8 { o.y = max(vf.minY + 8, a.minY + 40) ; o.x = a.minX - size.width - 30 }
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
            let spring = CASpringAnimation(keyPath: "transform.scale")
            spring.fromValue = 0.6
            spring.toValue = 1
            spring.damping = 11
            spring.stiffness = 170
            spring.mass = 0.9
            spring.duration = spring.settlingDuration
            layer.add(spring, forKey: "in")
            let rot = CASpringAnimation(keyPath: "transform.rotation.z")
            rot.fromValue = -0.08
            rot.toValue = 0
            rot.damping = 9
            rot.stiffness = 120
            rot.duration = rot.settlingDuration
            layer.add(rot, forKey: "tilt")
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 1
        }

        // Click anywhere else to close.
        after(0.15) { [weak self] in
            guard let self else { return }
            if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
                MainActor.assumeIsolated { QuoteCard.current?.dismiss() }
            }) { self.monitors.append(g) }
            if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown], handler: { e in
                MainActor.assumeIsolated {
                    if let c = QuoteCard.current, e.window !== c.panel { c.dismiss() }
                }
                return e
            }) { self.monitors.append(l) }
        }
        scheduleAutoClose(30)
    }

    private func scheduleAutoClose(_ s: Double) {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: s, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let c = QuoteCard.current else { return }
                if c.panel.frame.contains(NSEvent.mouseLocation) { c.scheduleAutoClose(8) } else { c.dismiss() }
            }
        }
    }

    func dismiss() {
        closeTimer?.invalidate()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        if QuoteCard.current === self { QuoteCard.current = nil }
        let p = panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { p.orderOut(nil) }
        })
    }

    private func copyCard() {
        let img = ShareCard.render(note: note, gift: gift)
        let ns = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([ns])
        copyButton?.title = "  Copied!"
        after(1.6) { [weak self] in self?.copyButton?.title = "  Copy card" }
    }

    private func saveCard() {
        let img = ShareCard.render(note: note, gift: gift)
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Hearth", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = dir.appendingPathComponent("Gift \(f.string(from: Date())).png")
        do {
            try Art.savePNG(img, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSLog("Hearth: could not save card: \(error)")
        }
    }
}

@MainActor
protocol GiftCardContent: AnyObject {
    var onClose: (() -> Void)? { get set }
    var onCopy: (() -> Void)? { get set }
    var onSave: (() -> Void)? { get set }
    var copyButton: NSButton! { get }
}

final class CardView: NSView, GiftCardContent {
    var onClose: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    private(set) var copyButton: NSButton!
    private let rarity: Rarity

    private let pad: CGFloat = 20
    private let ink = NSColor(hex: 0x3b2a20)
    private let muted = NSColor(hex: 0x8b7563)

    init(note: Note, gift: Gift) {
        rarity = gift.rarity
        let W = QuoteCard.width
        let inner = W - pad * 2

        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.12
        para.paragraphSpacing = 4
        let isLetter = gift.rarity == .legendary
        var body = note.text
        if isLetter { body = "Dear friend,\n" + body }
        let quoteAttr = NSAttributedString(string: body, attributes: [
            .font: QuoteCard.serif(isLetter ? 15.5 : 18.5, italic: isLetter, weight: isLetter ? .regular : .medium),
            .foregroundColor: NSColor(hex: 0x3b2a20),
            .paragraphStyle: para,
        ])
        let qh = ceil(quoteAttr.boundingRect(with: CGSize(width: inner, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 6
        let sigH: CGFloat = note.signature == nil ? 0 : 24
        let H = 16 + 34 + 14 + qh + sigH + 16 + 1 + 8 + 26 + 10
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        layer?.backgroundColor = .clear

        var y = H - 16 - 34
        let look = GiftArt.look(for: gift)
        let icon = NSImageView(frame: CGRect(x: pad - 2, y: y, width: 34, height: 34))
        let gimg = Pix.upscale(GiftArt.full(look), 6)
        icon.image = NSImage(cgImage: gimg, size: NSSize(width: gimg.width, height: gimg.height))
        icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)

        let titleColor: NSColor = gift.rarity == .common ? NSColor(hex: 0xa8362c) : NSColor(hex: gift.rarity == .rare ? 0xb07d12 : 0x8e1a22)
        let title = NSTextField(labelWithAttributedString: NSAttributedString(string: note.title, attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .bold), .kern: 1.4, .foregroundColor: titleColor,
        ]))
        title.frame = CGRect(x: pad + 42, y: y + 17, width: inner - 62, height: 15)
        addSubview(title)
        let df = DateFormatter(); df.dateFormat = "EEEE, MMM d"
        let sub = NSTextField(labelWithAttributedString: NSAttributedString(string: "\(df.string(from: Date())) · \(Holiday.countdown())", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular), .foregroundColor: muted,
        ]))
        sub.frame = CGRect(x: pad + 42, y: y + 1, width: inner - 42, height: 15)
        addSubview(sub)

        let close = FirstMouseButton(title: "", target: nil, action: nil)
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = muted
        close.frame = CGRect(x: W - pad - 14, y: H - 16 - 16, width: 18, height: 18)
        close.target = self; close.action = #selector(closeTapped)
        addSubview(close)

        y -= 14 + qh
        let quote = NSTextField(wrappingLabelWithString: "")
        quote.attributedStringValue = quoteAttr
        quote.frame = CGRect(x: pad - 2, y: y, width: inner + 4, height: qh)
        quote.isSelectable = false
        addSubview(quote)

        if let sig = note.signature {
            y -= sigH
            let s = NSTextField(labelWithAttributedString: NSAttributedString(string: sig, attributes: [
                .font: QuoteCard.serif(16, italic: true), .foregroundColor: NSColor(hex: 0x8e1a22),
            ]))
            s.alignment = .right
            s.frame = CGRect(x: pad, y: y, width: inner, height: 22)
            addSubview(s)
        }

        copyButton = button("  Copy card", symbol: "doc.on.doc", x: pad - 4, action: #selector(copyTapped))
        _ = button("  Save image", symbol: "square.and.arrow.down", x: copyButton.frame.maxX + 10, action: #selector(saveTapped))

        let count = Store.shared.openedCount
        let stat = NSTextField(labelWithAttributedString: NSAttributedString(string: "#\(max(1, count))", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: muted.a(0.8),
        ]))
        stat.alignment = .right
        stat.frame = CGRect(x: W - pad - 40, y: 15, width: 40, height: 14)
        addSubview(stat)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func button(_ title: String, symbol: String, x: CGFloat, action: Selector) -> NSButton {
        let b = FirstMouseButton(title: title, target: self, action: action)
        b.isBordered = false
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        b.imagePosition = .imageLeading
        b.contentTintColor = NSColor(hex: 0x7a4a2c)
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor(hex: 0x7a4a2c),
        ])
        b.sizeToFit()
        b.frame = CGRect(x: x, y: 10, width: b.frame.width + 4, height: 24)
        addSubview(b)
        return b
    }

    @objc private func closeTapped() { onClose?() }
    @objc private func copyTapped() { onCopy?() }
    @objc private func saveTapped() { onSave?() }

    override func draw(_ dirtyRect: NSRect) { CardView.paper(bounds, rarity: rarity, pad: pad, dividerY: 42) }

    static func paper(_ bounds: CGRect, rarity: Rarity, pad: CGFloat, dividerY: CGFloat) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let p = NSBezierPath.rrect(r, 16)
        let top: NSColor, bottom: NSColor
        switch rarity {
        case .common: top = NSColor(hex: 0xfffaf0); bottom = NSColor(hex: 0xf6e8d0)
        case .rare: top = NSColor(hex: 0xfffbea); bottom = NSColor(hex: 0xf6e3b0)
        case .legendary: top = NSColor(hex: 0xfff8f0); bottom = NSColor(hex: 0xf3dcc8)
        }
        gradient(bottom, top).draw(in: p, angle: 90)
        NSGraphicsContext.current?.saveGraphicsState()
        p.addClip()
        let band = CGRect(x: 0, y: bounds.height - 6, width: bounds.width, height: 6)
        let a: NSColor = rarity == .rare ? NSColor(hex: 0xe0b03a) : NSColor(hex: 0xc8323b)
        let b: NSColor = rarity == .legendary ? NSColor(hex: 0xf2c94c) : (rarity == .rare ? NSColor(hex: 0xfff3c4) : NSColor(hex: 0xfff4ea))
        a.setFill(); NSBezierPath(rect: band).fill()
        b.setFill()
        for x in stride(from: CGFloat(-10), to: bounds.width + 10, by: 12) {
            NSBezierPath.poly([P(x, band.minY), P(x + 5, band.minY), P(x + 11, band.maxY), P(x + 6, band.maxY)]).fill()
        }
        NSGraphicsContext.current?.restoreGraphicsState()
        NSColor(hex: 0xd9c3a0).setStroke()
        p.lineWidth = 1
        p.stroke()
        let d = NSBezierPath.segment(P(pad, dividerY), P(bounds.width - pad, dividerY))
        d.setLineDash([1.5, 3.5], count: 2, phase: 0)
        d.lineCapStyle = .round
        d.lineWidth = 1.2
        NSColor(hex: 0xc9b08e).setStroke()
        d.stroke()
    }
}

/// Card for a gift from a real person: who they are, their wish, and where to say hi.
final class SenderCardView: NSView, GiftCardContent {
    var onClose: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    private(set) var copyButton: NSButton!
    private let rarity: Rarity
    private let sender: Sender
    private let pad: CGFloat = 20
    private let ink = NSColor(hex: 0x3b2a20)
    private let muted = NSColor(hex: 0x8b7563)
    private let brown = NSColor(hex: 0x7a4a2c)

    init(note: Note, gift: Gift, sender p: Sender) {
        rarity = gift.rarity
        sender = p
        let W: CGFloat = 340
        let inner = W - pad * 2
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.1
        let wishAttr = NSAttributedString(string: "“\(p.wish)”", attributes: [
            .font: QuoteCard.serif(19, weight: .medium), .foregroundColor: NSColor(hex: 0x3b2a20), .paragraphStyle: para,
        ])
        let noteAttr = p.note.map { NSAttributedString(string: $0, attributes: [
            .font: QuoteCard.serif(14.5, italic: true), .foregroundColor: NSColor(hex: 0x7a4a2c), .paragraphStyle: para,
        ]) }
        func h(_ a: NSAttributedString) -> CGFloat {
            ceil(a.boundingRect(with: CGSize(width: inner, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4
        }
        let wishH = h(wishAttr)
        let noteH = noteAttr.map(h) ?? 0
        // Handles and "say hi" exist only for gifts from your circle; strangers stay anonymous.
        let hasChips = p.showsHandles && (p.xURL != nil || p.instagramURL != nil)
        let H = 16 + 44 + 16 + 13 + 4 + wishH + (noteH > 0 ? 8 + noteH : 0) + (hasChips ? 14 + 28 : 0) + 16 + 1 + 8 + 26 + 10
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true

        var y = H - 16 - 44
        let avatar = AvatarView(name: p.name, frame: CGRect(x: pad - 2, y: y, width: 44, height: 44))
        addSubview(avatar)
        let titleColor: NSColor = gift.rarity == .rare ? NSColor(hex: 0xb07d12) : NSColor(hex: 0xa8362c)
        addLabel(NSAttributedString(string: note.title, attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .bold), .kern: 1.4, .foregroundColor: titleColor,
        ]), CGRect(x: pad + 52, y: y + 27, width: inner - 70, height: 14))
        let nameLine = NSMutableAttributedString(string: p.name, attributes: [.font: QuoteCard.serif(19, weight: .bold), .foregroundColor: ink])
        if let city = p.city, !city.isEmpty {
            nameLine.append(NSAttributedString(string: "  · \(city)", attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: muted]))
        }
        addLabel(nameLine, CGRect(x: pad + 52, y: y + 2, width: inner - 52, height: 24))

        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = muted
        close.frame = CGRect(x: W - pad - 14, y: H - 16 - 16, width: 18, height: 18)
        addSubview(close)

        y -= 16 + 13
        addLabel(NSAttributedString(string: "THEIR WISH", attributes: [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .kern: 1.6, .foregroundColor: muted,
        ]), CGRect(x: pad, y: y, width: inner, height: 13))
        y -= 4 + wishH
        addWrapping(wishAttr, CGRect(x: pad - 2, y: y, width: inner + 4, height: wishH))
        if let noteAttr {
            y -= 8 + noteH
            addWrapping(noteAttr, CGRect(x: pad - 2, y: y, width: inner + 4, height: noteH))
        }
        if hasChips {
            y -= 14 + 28
            var x = pad - 2
            if let h = Sender.clean(p.x) {
                let c = chip("𝕏  @\(h)", bg: NSColor(hex: 0x1d1a18), action: #selector(openX), x: x, y: y)
                x = c.frame.maxX + 8
            }
            if let h = Sender.clean(p.instagram) {
                _ = chip("@\(h)", symbol: "camera", bg: NSColor(hex: 0xc2366e), action: #selector(openIG), x: x, y: y)
            }
        }

        copyButton = footerButton("  Copy card", symbol: "doc.on.doc", x: pad - 4, action: #selector(copyTapped))
        _ = footerButton("  Save image", symbol: "square.and.arrow.down", x: copyButton.frame.maxX + 10, action: #selector(saveTapped))
        let tag = p.demo ? "DEMO SENDER" : "#\(max(1, Store.shared.openedCount))"
        let stat = NSTextField(labelWithAttributedString: NSAttributedString(string: tag, attributes: [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .kern: p.demo ? 1 : 0, .foregroundColor: muted.a(0.85),
        ]))
        stat.alignment = .right
        stat.frame = CGRect(x: W - pad - 90, y: 16, width: 90, height: 13)
        addSubview(stat)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func addLabel(_ a: NSAttributedString, _ r: CGRect) {
        let l = NSTextField(labelWithAttributedString: a)
        l.frame = r
        l.lineBreakMode = .byTruncatingTail
        addSubview(l)
    }

    private func addWrapping(_ a: NSAttributedString, _ r: CGRect) {
        let l = NSTextField(wrappingLabelWithString: "")
        l.attributedStringValue = a
        l.isSelectable = false
        l.frame = r
        addSubview(l)
    }

    private func chip(_ title: String, symbol: String? = nil, bg: NSColor, action: Selector, x: CGFloat, y: CGFloat) -> NSButton {
        let b = FirstMouseButton(title: title, target: self, action: action)
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.backgroundColor = bg.cgColor
        b.layer?.cornerRadius = 14
        if let symbol {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            b.imagePosition = .imageLeading
            b.contentTintColor = .white
        }
        b.attributedTitle = NSAttributedString(string: (symbol == nil ? "" : " ") + title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        b.sizeToFit()
        b.frame = CGRect(x: x, y: y, width: b.frame.width + 26, height: 28)
        b.toolTip = sender.demo ? "Demo sender — real people's handles arrive once Hearth's backend is live" : "Say hi"
        if sender.demo { b.isEnabled = false; b.alphaValue = 0.5 }
        addSubview(b)
        return b
    }

    private func footerButton(_ title: String, symbol: String, x: CGFloat, action: Selector) -> NSButton {
        let b = FirstMouseButton(title: title, target: self, action: action)
        b.isBordered = false
        b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        b.imagePosition = .imageLeading
        b.contentTintColor = brown
        b.attributedTitle = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: brown])
        b.sizeToFit()
        b.frame = CGRect(x: x, y: 10, width: b.frame.width + 4, height: 24)
        addSubview(b)
        return b
    }

    @objc private func closeTapped() { onClose?() }
    @objc private func copyTapped() { onCopy?() }
    @objc private func saveTapped() { onSave?() }
    @objc private func openX() { if !sender.demo, let u = sender.xURL { NSWorkspace.shared.open(u) } }
    @objc private func openIG() { if !sender.demo, let u = sender.instagramURL { NSWorkspace.shared.open(u) } }

    override func draw(_ dirtyRect: NSRect) { CardView.paper(bounds, rarity: rarity, pad: pad, dividerY: 42) }
}

/// Round avatar with the person's initial in a colour picked from their name.
final class AvatarView: NSView {
    private let name: String
    init(name: String, frame: CGRect) { self.name = name; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let palette: [UInt32] = [0xE8384A, 0x34A35A, 0x4A8CFF, 0xB06CFF, 0xF39A3A, 0x2CB8B0, 0xE0559A]
        let h = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let c = NSColor(hex: palette[h % palette.count])
        let r = bounds.insetBy(dx: 1, dy: 1)
        gradient(c.mix(.black, 0.12), c.mix(.white, 0.12)).draw(in: NSBezierPath(ovalIn: r), angle: 90)
        NSColor.white.a(0.9).setStroke()
        let ring = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)); ring.lineWidth = 2; ring.stroke()
        let initial = String(name.prefix(1)).uppercased()
        let a = NSAttributedString(string: initial, attributes: [.font: QuoteCard.serif(20, weight: .bold), .foregroundColor: NSColor.white])
        let s = a.size()
        a.draw(at: P(bounds.midX - s.width / 2, bounds.midY - s.height / 2))
    }
}
