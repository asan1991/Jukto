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
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                              queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.configure() }
            }
        }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); configure() }
    deinit { if let o = observer { NotificationCenter.default.removeObserver(o) } }

    /// The frosted layer behind everything (only in a Liquid Glass theme).
    private func setGlass(_ on: Bool) {
        if !on { glass?.removeFromSuperview(); glass = nil; glassTint?.removeFromSuperview(); glassTint = nil; return }
        guard glass == nil else { return }
        let v: NSView
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            v = NSGlassEffectView()
        } else {
            v = Self.blurView()
        }
        #else
        v = Self.blurView()
        #endif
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

    /// 1.4.0 lays the window out wide, so every option fits on one line. A window kept narrow from an
    /// earlier version is widened once (centred on its old position, kept on screen); later sizes are the user's.
    private static func widenOnce(_ w: NSWindow) {
        let key = "widenedForWideLayout"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard w.frame.width < 900, let visible = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
        var f = w.frame
        let width = min(920, visible.width), height = min(max(f.height, 680), visible.height)
        f.origin.x = min(max(visible.minX, f.midX - width / 2), visible.maxX - width)
        f.origin.y = min(max(visible.minY, f.maxY - height), visible.maxY - height)
        f.size = CGSize(width: width, height: height)
        DispatchQueue.main.async { w.setFrame(f, display: true, animate: false) }
    }

    private func configure() {
        guard let w = window else { return }
        if isMain {
            w.identifier = NSUserInterfaceItemIdentifier(JuktoConstants.mainWindowIdentifier)
            w.delegate = WindowCloseInterceptor.shared
            EdgeSnapper.attach(to: w)        // drag to a screen edge: half screen / full screen, like Finder
            Self.widenOnce(w)
        }
        w.isOpaque = false
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        // Free-form window, like Finder: any size, any edge or corner, snapping to screen edges, full screen.
        w.styleMask.formUnion([.resizable, .miniaturizable, .closable])
        w.collectionBehavior.formUnion([.fullScreenPrimary, .managed])

        let dark = w.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let isGlass = JuktoTheme.current.isGlass
        setGlass(isGlass)
        if isGlass {
            w.backgroundColor = .clear
            glassTint?.layer?.backgroundColor = dark
                ? NSColor(srgbRed: 16/255, green: 22/255, blue: 36/255, alpha: 0.72).cgColor
                : NSColor(white: 1, alpha: 0.78).cgColor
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
