import SwiftUI
import AppKit

/// The red close button hides (not destroys) the main window, so it reopens instantly from the menu bar or Dock.
final class WindowCloseInterceptor: NSObject, NSWindowDelegate {
    static let shared = WindowCloseInterceptor()
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}

/// What the header needs to know about the window.
@MainActor
final class WindowState: ObservableObject {
    static let shared = WindowState()
    @Published var fullScreen = false
    /// Room the red, yellow and green buttons take.
    static var lightsWidth: CGFloat = 92
}

/// Tags the window, gives it the chosen theme and installs the close interceptor.
/// Monochrome: plain 95% alpha, no blur (costs no GPU time). Liquid Glass: the desktop shows through frosted glass
/// (macOS 26 Liquid Glass where available, the system's behind-window blur on macOS 14 and 15).
struct TranslucentWindowBackground: NSViewRepresentable {
    /// false for the secondary windows (About, Report a Problem): same look, but not tagged as the main window.
    var isMain = true
    func makeNSView(context: Context) -> NSView { let v = WindowTaggingView(); v.isMain = isMain; return v }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class WindowTaggingView: NSView {
    var isMain = true
    private var glass: NSView?
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configure()
        if a11yObserver == nil {
            a11yObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.configure() }
            }
        }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                              queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.configure() }
            }
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); configure() }
    deinit {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
        if let o = a11yObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        frameObservers.forEach { NotificationCenter.default.removeObserver($0) }
    }
    private var a11yObserver: NSObjectProtocol?

    // MARK: light under the pointer
    /// A soft, wide light that follows the pointer, drawn behind the glass cards so they look lit from within.
    /// It is one Core Animation layer moved on the GPU (no SwiftUI redraw), and only while the window is key.
    private var glowView: NSView?
    private var glowLayer: CAGradientLayer?
    private var tracking: NSTrackingArea?
    private static let glowSize: CGFloat = 760          // twice the 1.4.0 area

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        guard isMain else { return }
        let t = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseMoved(with event: NSEvent) { moveGlow(to: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { moveGlow(to: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { glowLayer?.opacity = 0 }

    private func moveGlow(to p: CGPoint) {
        guard let layer = glowLayer, JuktoMotion.enabled else { glowLayer?.opacity = 0; return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.12)       // a short glide, so the light trails the pointer smoothly
        layer.position = p
        layer.opacity = 1
        CATransaction.commit()
    }

    private func installGlow(dark: Bool) {
        guard isMain else { return }
        if glowView == nil {
            let v = NSView(frame: bounds)
            v.autoresizingMask = [.width, .height]
            v.wantsLayer = true
            v.layer?.masksToBounds = true
            let g = CAGradientLayer()
            g.type = .radial
            g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
            g.bounds = CGRect(x: 0, y: 0, width: Self.glowSize, height: Self.glowSize)
            g.opacity = 0
            v.layer?.addSublayer(g)
            glowView = v; glowLayer = g
        }
        // a third of the 1.4.0 strength
        let a: CGFloat = dark ? 0.025 : 0.12
        glowLayer?.colors = [NSColor(white: 1, alpha: a).cgColor, NSColor(white: 1, alpha: a * 0.4).cgColor,
                             NSColor(white: 1, alpha: 0).cgColor]
        glowLayer?.locations = [0, 0.45, 1]
        if let v = glowView { addSubview(v, positioned: .above, relativeTo: nil) }   // above the glass and its tint
        if !JuktoMotion.enabled { glowLayer?.opacity = 0 }
    }

    /// The frosted layer behind everything (only in a Liquid Glass theme).
    private func setGlass(_ on: Bool) {
        if !on { glass?.removeFromSuperview(); glass = nil; glassTint?.removeFromSuperview(); glassTint = nil; return }
        guard glass == nil else { return }
        // Matte (frosted) glass on every macOS: the system blur behind the window, not the clear Liquid Glass.
        let v: NSView = Self.blurView()
        v.frame = bounds
        v.autoresizingMask = [.width, .height]
        // a deep-navy tint in the dark glass theme (as in the design); none in the light one
        let tint = NSView(frame: bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        addSubview(v)
        addSubview(tint)
        glassTint = tint
        glass = v
    }
    private var glassTint: NSView?

    private static func blurView() -> NSVisualEffectView {
        let e = NSVisualEffectView()
        e.material = .hudWindow
        e.blendingMode = .behindWindow
        e.state = .active
        return e
    }

    /// The 1.8 layout wants a little more width than the earlier ones: a window kept from before is widened once
    /// (centred on its old position, kept on screen); later sizes are the person's own.
    private static func widenOnce(_ w: NSWindow) {
        let key = "widenedForFrameLayout"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard w.frame.width < 960, let visible = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
        var f = w.frame
        let width = min(1000, visible.width), height = min(max(f.height, 700), visible.height)
        f.origin.x = min(max(visible.minX, f.midX - width / 2), visible.maxX - width)
        f.origin.y = min(max(visible.minY, f.maxY - height), visible.maxY - height)
        f.size = CGSize(width: width, height: height)
        DispatchQueue.main.async { w.setFrame(f, display: true, animate: false) }
    }

    // MARK: the red, yellow and green buttons
    /// In the middle of the header line, not in the corner above it. The system puts them back whenever it lays the
    /// title bar out again, so this follows every size change.
    private var frameObservers: [NSObjectProtocol] = []
    private func followFrame(of w: NSWindow) {
        guard frameObservers.isEmpty else { return }
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didBecomeKeyNotification,
                     NSWindow.didResignKeyNotification, NSWindow.didEnterFullScreenNotification,
                     NSWindow.willExitFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            frameObservers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if note.name == NSWindow.didEnterFullScreenNotification { WindowState.shared.fullScreen = true }
                    if note.name == NSWindow.willExitFullScreenNotification { WindowState.shared.fullScreen = false }
                    self?.placeLights()
                }
            })
        }
    }

    private func placeLights() {
        guard isMain, let w = window, !w.styleMask.contains(.fullScreen),
              let close = w.standardWindowButton(.closeButton), let mini = w.standardWindowButton(.miniaturizeButton),
              let zoom = w.standardWindowButton(.zoomButton), let bar = close.superview, let holder = bar.superview else { return }
        let height = JuktoBar.header * JuktoZoom.scale
        let frame = NSRect(x: 0, y: w.frame.height - height, width: w.frame.width, height: height)
        if holder.frame != frame { holder.frame = frame }
        if bar.frame.size != frame.size { bar.frame = NSRect(origin: .zero, size: frame.size) }
        let step = max(20, mini.frame.minX - close.frame.minX)
        for (i, b) in [close, mini, zoom].enumerated() {
            b.setFrameOrigin(NSPoint(x: 20 + CGFloat(i) * step, y: ((height - b.frame.height) / 2).rounded()))
        }
        WindowState.lightsWidth = 20 + step * 2 + zoom.frame.width + 16
    }

    private func configure() {
        guard let w = window else { return }
        if isMain {
            w.identifier = NSUserInterfaceItemIdentifier(JuktoConstants.mainWindowIdentifier)
            w.delegate = WindowCloseInterceptor.shared
            EdgeSnapper.attach(to: w)        // drag to a screen edge: half screen / full screen, like Finder
            Self.widenOnce(w)
            followFrame(of: w)
            DispatchQueue.main.async { [weak self] in self?.placeLights() }
            DesignPreview.arrange(w)
        }
        let transparent = JuktoMotion.transparent
        w.isOpaque = !transparent
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        // Free-form window, like Finder: any size, any edge or corner, snapping to screen edges, full screen.
        w.styleMask.formUnion([.resizable, .miniaturizable, .closable])
        w.collectionBehavior.formUnion([.fullScreenPrimary, .managed])

        let dark = w.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let isGlass = JuktoTheme.current.isGlass && transparent
        setGlass(isGlass)
        defer { installGlow(dark: dark) }
        if !transparent {
            // Settings → Appearance → Turn off transparency (or the macOS accessibility setting): a solid window.
            w.backgroundColor = dark ? NSColor(srgbRed: 13/255, green: 19/255, blue: 34/255, alpha: 1)
                                     : NSColor.white
        } else if isGlass {
            w.backgroundColor = .clear
            glassTint?.layer?.backgroundColor = dark
                ? NSColor(srgbRed: 13/255, green: 19/255, blue: 34/255, alpha: 0.86).cgColor
                : NSColor(white: 1, alpha: 0.84).cgColor
        } else if dark {
            // Dark theme: pure black at 95%, so the desktop shows through a little.
            w.backgroundColor = NSColor.black.withAlphaComponent(JuktoConstants.darkWindowAlpha)
        } else {
            var color = NSColor.windowBackgroundColor
            w.effectiveAppearance.performAsCurrentDrawingAppearance {
                let resolved = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? NSColor.windowBackgroundColor
                color = resolved.withAlphaComponent(JuktoConstants.darkWindowAlpha)
            }
            w.backgroundColor = color
        }
    }
}

/// Finder-style edge snapping for the main window: drag it by its top (or any empty area) until the pointer
/// touches the left or right edge of the screen → it fills that half; the top edge → it fills the screen.
/// A translucent preview shows where it will land; letting go there snaps it. Works on macOS 14 too, where the
/// system has no window tiling, and for this borderless-looking window, which macOS 15 tiling skips.
@MainActor
final class EdgeSnapper {
    private static var attached = Set<ObjectIdentifier>()
    private static var instances: [EdgeSnapper] = []

    static func attach(to window: NSWindow) {
        guard attached.insert(ObjectIdentifier(window)).inserted else { return }
        instances.append(EdgeSnapper(window))
    }

    private enum Zone: Equatable { case left, right, full }
    private weak var window: NSWindow?
    private var timer: Timer?
    private var zone: Zone?
    private var preview: NSWindow?
    private var startFrame: NSRect?

    private init(_ window: NSWindow) {
        self.window = window
        NotificationCenter.default.addObserver(forName: NSWindow.willMoveNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dragBegan() }
        }
    }

    private func dragBegan() {
        guard timer == nil, NSEvent.pressedMouseButtons & 1 == 1 else { return }
        startFrame = window?.frame
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)       // keeps ticking while the window is being dragged
        timer = t
    }

    private func tick() {
        guard let window else { stop(); return }
        if NSEvent.pressedMouseButtons & 1 == 0 {             // released
            if let z = zone, let screen = screen(at: NSEvent.mouseLocation) {
                let target = frame(for: z, on: screen)
                window.setFrame(target, display: true, animate: true)
            }
            stop()
            return
        }
        // Only a real drag of the window counts, not a click on the background.
        if let s = startFrame, s.origin == window.frame.origin { return }
        let p = NSEvent.mouseLocation
        guard let screen = screen(at: p) else { setZone(nil, on: nil); return }
        let f = screen.frame, edge: CGFloat = 3
        var z: Zone?
        if p.x <= f.minX + edge, !hasScreen(beyond: NSPoint(x: f.minX - 10, y: p.y)) { z = .left }
        else if p.x >= f.maxX - edge, !hasScreen(beyond: NSPoint(x: f.maxX + 10, y: p.y)) { z = .right }
        else if p.y >= f.maxY - edge, !hasScreen(beyond: NSPoint(x: p.x, y: f.maxY + 10)) { z = .full }
        setZone(z, on: screen)
    }

    private func setZone(_ z: Zone?, on screen: NSScreen?) {
        guard z != zone else { return }
        zone = z
        guard let z, let screen else { preview?.orderOut(nil); return }
        let target = frame(for: z, on: screen)
        let pv = preview ?? makePreview()
        preview = pv
        if !pv.isVisible {
            pv.setFrame(window?.frame ?? target, display: false)
            pv.orderFront(nil)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            pv.animator().setFrame(target, display: true)
        }
    }

    private func makePreview() -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .floating
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.transient, .ignoresCycle]
        let v = NSView()
        v.wantsLayer = true
        v.layer?.cornerRadius = 12
        v.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        v.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor
        v.layer?.borderWidth = 1.5
        w.contentView = v
        return w
    }

    private func frame(for z: Zone, on screen: NSScreen) -> NSRect {
        let v = screen.visibleFrame, gap: CGFloat = 4
        switch z {
        case .full: return v.insetBy(dx: gap, dy: gap)
        case .left: return NSRect(x: v.minX + gap, y: v.minY + gap, width: v.width / 2 - gap * 1.5, height: v.height - gap * 2)
        case .right: return NSRect(x: v.midX + gap / 2, y: v.minY + gap, width: v.width / 2 - gap * 1.5, height: v.height - gap * 2)
        }
    }

    private func screen(at p: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? window?.screen
    }
    private func hasScreen(beyond p: NSPoint) -> Bool {
        NSScreen.screens.contains { NSMouseInRect(p, $0.frame, false) }
    }

    private func stop() {
        timer?.invalidate(); timer = nil
        zone = nil; startFrame = nil
        preview?.orderOut(nil)
    }
}
