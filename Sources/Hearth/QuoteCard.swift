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
        retitle(copyButton, "Copied!")
        after(1.6) { [weak self] in self.map { $0.retitle($0.copyButton, "Copy card") } }
    }

    /// Change a button's words but keep its look (and the gap after its icon, if it has one).
    private func retitle(_ b: NSButton?, _ text: String) {
        guard let b else { return }
        let style = b.attributedTitle.length > 0 ? b.attributedTitle.attributes(at: 0, effectiveRange: nil) : [:]
        b.attributedTitle = NSAttributedString(string: (b.image != nil ? "  " : "") + text, attributes: style)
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

/// A gift from a real person, as a postcard from their city: their wish written on the left; on the right a stamp,
/// cancelled with a postmark that names their city, and their name on the address lines (handles too, for people in
/// your circle; strangers stay anonymous).
final class SenderCardView: NSView, GiftCardContent {
    var onClose: (() -> Void)?
    var onCopy: (() -> Void)?
    var onSave: (() -> Void)?
    private(set) var copyButton: NSButton!
    private let rarity: Rarity
    private let sender: Sender
    private let arrived: Date
    private let pad: CGFloat = 22
    private let ink = NSColor(hex: 0x3b2a20)
    private let muted = NSColor(hex: 0x8b7563)
    private let brown = NSColor(hex: 0x7a4a2c)
    private static let width: CGFloat = 420
    private static let split: CGFloat = 248          // the postcard's middle line
    private static let lineH: CGFloat = 26
    private var contentTop: CGFloat = 0, addressTop: CGFloat = 0, addressLines = 1

    init(note: Note, gift: Gift, sender p: Sender) {
        rarity = gift.rarity
        sender = p
        arrived = gift.arrived
        let W = SenderCardView.width, split = SenderCardView.split, lineH = SenderCardView.lineH
        let leftX = pad, leftW = split - 16 - pad
        let rightX = split + 16, rightW = W - pad - rightX
        let city = p.city?.trimmingCharacters(in: .whitespaces).nilIfEmpty

        let para = NSMutableParagraphStyle(); para.lineHeightMultiple = 1.08
        let wishAttr = NSAttributedString(string: "“\(p.wish)”", attributes: [
            .font: QuoteCard.serif(19, italic: true), .foregroundColor: ink, .paragraphStyle: para,
        ])
        let noteColor = brown
        let noteAttr = p.note.map { NSAttributedString(string: $0, attributes: [
            .font: QuoteCard.serif(14, italic: true), .foregroundColor: noteColor, .paragraphStyle: para,
        ]) }
        func h(_ a: NSAttributedString, _ w: CGFloat) -> CGFloat {
            ceil(a.boundingRect(with: CGSize(width: w, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4
        }
        let wishH = h(wishAttr, leftW)
        let noteH = noteAttr.map { h($0, leftW) } ?? 0
        let leftH = wishH + (noteH > 0 ? 10 + noteH : 0)
        // Handles exist only for gifts from your circle; strangers stay anonymous.
        let handles: [(String, Selector)] = p.showsHandles
            ? [Sender.clean(p.x).map { ("𝕏 @\($0)", #selector(SenderCardView.openX)) }, Sender.clean(p.instagram).map { ("Instagram @\($0)", #selector(SenderCardView.openIG)) }].compactMap { $0 }
            : []
        let lines = city == nil ? 1 : 2
        let rightH = 70 + 16 + CGFloat(lines) * lineH + CGFloat(handles.count) * 20
        let content = max(leftH, rightH)
        let H = 18 + 14 + 16 + content + 20 + 42
        super.init(frame: CGRect(x: 0, y: 0, width: W, height: H))
        wantsLayer = true
        addressLines = lines

        // who it's from (stranger, someone in your circle), and close
        let titleColor: NSColor = gift.rarity == .rare ? NSColor(hex: 0xa0700c) : NSColor(hex: 0xa8362c)
        addLabel(NSAttributedString(string: note.title, attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .bold), .kern: 1.4, .foregroundColor: titleColor,
        ]), CGRect(x: pad, y: H - 18 - 14, width: W - pad * 2 - 30, height: 14))
        let close = FirstMouseButton(title: "", target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")?.withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        close.contentTintColor = muted
        close.frame = CGRect(x: W - pad - 14, y: H - 18 - 15, width: 18, height: 18)
        addSubview(close)

        // the message side: their wish
        contentTop = H - 18 - 14 - 16
        var y = contentTop - wishH
        addWrapping(wishAttr, CGRect(x: leftX - 2, y: y, width: leftW + 4, height: wishH))
        if let noteAttr {
            y -= 10 + noteH
            addWrapping(noteAttr, CGRect(x: leftX - 2, y: y, width: leftW + 4, height: noteH))
        }

        // the address side: stamp and postmark (drawn), then who it's from, on ruled lines
        addressTop = contentTop - 70 - 16
        addLabel(NSAttributedString(string: "FROM", attributes: [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .bold), .kern: 1.4, .foregroundColor: muted,
        ]), CGRect(x: rightX, y: addressTop + 2, width: 60, height: 12))
        addLabel(NSAttributedString(string: p.name, attributes: [.font: QuoteCard.serif(18, weight: .semibold), .foregroundColor: ink]),
                 CGRect(x: rightX, y: addressTop - lineH + 3, width: rightW, height: 22))
        if let city {
            addLabel(NSAttributedString(string: city, attributes: [.font: QuoteCard.serif(15, italic: true), .foregroundColor: brown]),
                     CGRect(x: rightX, y: addressTop - 2 * lineH + 4, width: rightW, height: 20))
        }
        var hy = addressTop - CGFloat(lines) * lineH - 20
        for (title, action) in handles {
            let b = cardLink(title, target: self, action: action, color: brown)
            b.frame.origin = P(rightX - 4, hy)
            b.toolTip = p.demo ? "Demo sender: real people's handles arrive once Hearth's backend is live" : "Say hi"
            if p.demo { b.isEnabled = false; b.alphaValue = 0.5 }
            addSubview(b)
            hy -= 20
        }

        // keep it, share it
        copyButton = cardLink("Copy card", target: self, action: #selector(copyTapped), color: brown)
        copyButton.frame.origin = P(pad - 4, 10)
        addSubview(copyButton)
        let save = cardLink("Save image", target: self, action: #selector(saveTapped), color: brown)
        save.frame.origin = P(copyButton.frame.maxX + 8, 10)
        addSubview(save)
        let tag = p.demo ? "Sample postcard" : "Gift #\(max(1, Store.shared.openedCount))"
        let stat = NSTextField(labelWithAttributedString: NSAttributedString(string: tag, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: muted.a(0.85),
        ]))
        stat.alignment = .right
        stat.frame = CGRect(x: W - pad - 140, y: 15, width: 140, height: 15)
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

    @objc private func closeTapped() { onClose?() }
    @objc private func copyTapped() { onCopy?() }
    @objc private func saveTapped() { onSave?() }
    @objc private func openX() { if !sender.demo, let u = sender.xURL { NSWorkspace.shared.open(u) } }
    @objc private func openIG() { if !sender.demo, let u = sender.instagramURL { NSWorkspace.shared.open(u) } }

    override func draw(_ dirtyRect: NSRect) {
        let W = bounds.width, split = SenderCardView.split, rightX = split + 16
        Letter.paper(bounds, pad: pad, dividerY: 42, rarity: rarity)
        // the postcard's middle line
        NSColor(hex: 0xd9c3a0).setFill()
        NSBezierPath(rect: CGRect(x: split, y: 42 + 18, width: 1, height: contentTop - 42 - 18 + 4)).fill()
        // address lines
        Letter.rules(top: addressTop, x: rightX, width: W - pad - rightX, lines: addressLines)
        // the stamp, top right, and a postmark from their city cancelling it
        let st = NoteArt.stamp()
        let sr = CGRect(x: W - pad - 39, y: contentTop - 44, width: 39, height: 42)
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.translateBy(x: sr.midX, y: sr.midY); ctx.rotate(by: 0.07); ctx.translateBy(x: -sr.midX, y: -sr.midY)
            ctx.setShadow(offset: CGSize(width: 1.5, height: -1.5), blur: 0, color: NSColor(hex: 0x3b2a20).withAlphaComponent(0.18).cgColor)
            ctx.draw(st, in: sr)
            ctx.restoreGState()
        }
        let place = sender.city.map { String($0.uppercased().prefix(16)) }?.nilIfEmpty
        var ring = place.map { "\($0) ✶ SLEIGH POST ✶ " } ?? "SLEIGH POST ✶ HEARTH ✶ "
        if ring.count < 30 { ring += "HEARTH ✶ " }
        Letter.postmark(center: P(sr.minX - 22, sr.midY - 10), radius: 31, day: Letter.day(arrived), hour: Letter.hour(arrived), angle: -0.24, words: ring)
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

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
