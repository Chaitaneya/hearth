import AppKit

/// Hearth's size setting: everything is authored at Medium (1.0); Small draws it at 2/3, so 3-point art
/// pixels become 2-point pixels and stay perfectly crisp.
enum UI {
    nonisolated(unsafe) static var k: CGFloat = 1
}

/// Borderless, transparent, non-activating window that floats on every Space.
/// It ignores the mouse except where its `hitTest` says there is something solid,
/// so clicks pass straight through to whatever app is underneath.
final class PetPanel: NSPanel {
    var hitShape: (CGPoint) -> Bool = { _ in true }
    var isDragging = false
    /// How much this window's art is scaled (UI.k for Hearth's things, 1 for cards and full-screen layers).
    let k: CGFloat

    /// `size` is in design points (Medium); the window itself is `size × k`.
    init(size: CGSize, scaled: Bool = true) {
        k = scaled ? UI.k : 1
        super.init(contentRect: CGRect(origin: .zero, size: CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        appearance = NSAppearance(named: .aqua)   // the art and cards are drawn for the light look, Dark mode or not
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Layer-hosting view; handles click vs. drag and moves the window while dragging.
/// Controllers draw into `root`, in design points; `root` is scaled by the size setting.
final class PetView: NSView {
    let root = CALayer()
    private let host = CALayer()
    let k: CGFloat
    var onClick: ((CGPoint) -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var canDrag: (CGPoint) -> Bool = { _ in true }

    private var downScreen = CGPoint.zero
    private var downOrigin = CGPoint.zero
    private var downPoint = CGPoint.zero
    private var dragging = false

    init(size: CGSize, scaled: Bool = true) {
        k = scaled ? UI.k : 1
        super.init(frame: CGRect(origin: .zero, size: CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())))
        host.frame = bounds
        root.anchorPoint = .zero
        root.bounds = CGRect(origin: .zero, size: size)
        root.position = .zero
        root.contentsScale = Art.scale
        if k != 1 { root.setAffineTransform(CGAffineTransform(scaleX: k, y: k)) }
        host.addSublayer(root)
        layer = host
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with event: NSEvent) { MouseRouter.shared.update() }
    override func mouseExited(with event: NSEvent) { MouseRouter.shared.update() }

    override func mouseDown(with e: NSEvent) {
        guard let w = window else { return }
        downScreen = NSEvent.mouseLocation
        downOrigin = w.frame.origin
        let v = convert(e.locationInWindow, from: nil)
        downPoint = P(v.x / k, v.y / k)
        dragging = false
    }

    override func mouseDragged(with e: NSEvent) {
        guard let w = window as? PetPanel else { return }
        let p = NSEvent.mouseLocation
        let dx = p.x - downScreen.x, dy = p.y - downScreen.y
        if !dragging {
            guard hypot(dx, dy) > 3, canDrag(downPoint) else { return }
            dragging = true
            w.isDragging = true
            onDragBegan?()
        }
        w.setFrameOrigin(P(downOrigin.x + dx, downOrigin.y + dy))
        onDragMoved?()
    }

    override func mouseUp(with e: NSEvent) {
        if dragging {
            dragging = false
            (window as? PetPanel)?.isDragging = false
            onDragEnded?()
            MouseRouter.shared.update()
        } else {
            onClick?(downPoint)
        }
    }
}

/// Decides, per mouse move, whether each pet window should catch the mouse.
/// Event-driven (no polling): costs nothing while the mouse is still.
@MainActor
final class MouseRouter {
    static let shared = MouseRouter()
    private var panels: [PetPanel] = []
    private var monitors: [Any] = []

    func register(_ p: PetPanel) { panels.append(p) }
    func unregister(_ p: PetPanel) { panels.removeAll { $0 === p } }

    func start() {
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { _ in
            MainActor.assumeIsolated { MouseRouter.shared.update() }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: { e in
            MainActor.assumeIsolated { MouseRouter.shared.update() }
            return e
        }) { monitors.append(l) }
    }

    func update() {
        let p = NSEvent.mouseLocation
        for w in panels where w.isVisible && !w.isDragging {
            let f = w.frame
            let inside = f.contains(p) && w.hitShape(P((p.x - f.minX) / w.k, (p.y - f.minY) / w.k))
            if w.ignoresMouseEvents == inside { w.ignoresMouseEvents = !inside }
        }
    }
}

/// Button that works on the first click even though the app is never active.
final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One full-screen, click-through layer for celebrations (sparks, confetti, snow shaken off the tree),
/// so they can fly past the edges of the small window they come from instead of being clipped.
@MainActor
enum FX {
    private static var panel: PetPanel?
    static var level: NSWindow.Level = .floating { didSet { panel?.level = level } }

    /// A layer lying exactly over `owner`'s content, in the same design coordinates as its `root`,
    /// that nothing clips. It removes itself after `seconds`.
    static func host(over owner: PetPanel, for seconds: Double) -> CALayer {
        let p = ensure(owner.screen ?? NSScreen.main ?? NSScreen.screens[0])
        let k = owner.k
        let c = CALayer()
        c.anchorPoint = .zero
        c.bounds = CGRect(x: 0, y: 0, width: owner.frame.width / k, height: owner.frame.height / k)
        c.position = P(owner.frame.minX - p.frame.minX, owner.frame.minY - p.frame.minY)
        if k != 1 { c.setAffineTransform(CGAffineTransform(scaleX: k, y: k)) }
        p.contentView?.layer?.addSublayer(c)
        after(seconds) { c.removeFromSuperlayer() }
        return c
    }

    private static func ensure(_ screen: NSScreen) -> PetPanel {
        let f = screen.frame
        if let p = panel {
            if p.frame != f { p.setFrame(f, display: false) }
            if !p.isVisible { p.orderFrontRegardless() }
            return p
        }
        let p = PetPanel(size: f.size, scaled: false)
        p.setFrame(f, display: false)
        p.ignoresMouseEvents = true                         // never registered with MouseRouter: always click-through
        let v = NSView(frame: CGRect(origin: .zero, size: f.size))
        v.layer = CALayer()
        v.wantsLayer = true
        v.autoresizingMask = [.width, .height]
        p.contentView = v
        p.level = level
        p.orderFrontRegardless()
        panel = p
        return p
    }
}
