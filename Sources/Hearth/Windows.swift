import AppKit

/// Borderless, transparent, non-activating window that floats on every Space.
/// It ignores the mouse except where its `hitTest` says there is something solid,
/// so clicks pass straight through to whatever app is underneath.
final class PetPanel: NSPanel {
    var hitShape: (CGPoint) -> Bool = { _ in true }
    var isDragging = false

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size),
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
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Layer-hosting view; handles click vs. drag and moves the window while dragging.
final class PetView: NSView {
    let root = CALayer()
    var onClick: ((CGPoint) -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: (() -> Void)?
    var onDragEnded: (() -> Void)?
    var canDrag: (CGPoint) -> Bool = { _ in true }

    private var downScreen = CGPoint.zero
    private var downOrigin = CGPoint.zero
    private var downPoint = CGPoint.zero
    private var dragging = false

    init(size: CGSize) {
        super.init(frame: CGRect(origin: .zero, size: size))
        root.frame = bounds
        root.contentsScale = Art.scale
        layer = root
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
        downPoint = convert(e.locationInWindow, from: nil)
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
            let inside = f.contains(p) && w.hitShape(P(p.x - f.minX, p.y - f.minY))
            if w.ignoresMouseEvents == inside { w.ignoresMouseEvents = !inside }
        }
    }
}

/// Button that works on the first click even though the app is never active.
final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
