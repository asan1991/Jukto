import SwiftUI
import AppKit
import CoreText

// MARK: - Fonts
/// Manrope (interface, Latin + Cyrillic) and JetBrains Mono (timecodes, speed, progress, sizes, versions),
/// both SIL Open Font License, bundled in Resources/Fonts and registered for this process at launch.
enum JuktoFonts {
    static func register() {
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
    }
}

extension Font {
    /// Manrope at the given size and weight.
    static func jukto(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face: String
        switch weight {
        case .bold, .heavy, .black: face = "Manrope-Bold"
        case .semibold: face = "Manrope-SemiBold"
        case .medium: face = "Manrope-Medium"
        default: face = "Manrope-Regular"
        }
        return .custom(face, size: size)
    }
    /// JetBrains Mono (tabular figures) at the given size.
    static func juktoMono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let face = (weight == .regular || weight == .light || weight == .thin || weight == .ultraLight)
            ? "JetBrainsMono-Regular" : "JetBrainsMono-Medium"
        return .custom(face, size: size)
    }
}

// MARK: - Tokens
extension Color {
    static let juktoLavender = Color("JuktoLavender")
    static let juktoRosewood = Color("JuktoRosewood")
    static let juktoCoral    = Color("JuktoCoral")
    static let juktoBronze   = Color("JuktoBronze")
    static let juktoSuccess  = Color("JuktoSuccess")
}

/// The flat surfaces of the "Frame" design (1.8): the picture carries the colour, everything around it stays quiet.
/// Each one follows the light / dark look by itself.
extension Color {
    private static func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    private static func pair(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    /// The app's own blue, whatever accent colour is chosen in System Settings: white text stays readable on it.
    static let juktoBlue   = Color("AccentColor")
    static let juktoInk    = pair(dark: rgb(0xf5f8ff), light: rgb(0x0f1728))
    static let juktoSub    = pair(dark: rgb(0xa7b2ca), light: rgb(0x55617a))
    /// Buttons and segmented controls.
    static let juktoRaise  = pair(dark: rgb(0xa9bdf0, 0.12), light: rgb(0x194ba5, 0.10))
    /// The chosen segment, lying on `juktoRaise`.
    static let juktoChosen = pair(dark: rgb(0x0b1120), light: rgb(0xffffff))
    /// The downloads shelf.
    static let juktoPanel  = pair(dark: rgb(0xa9bdf0, 0.05), light: rgb(0x0f4baf, 0.05))
    static let juktoLine   = pair(dark: rgb(0xffffff, 0.12), light: rgb(0x0f1728, 0.13))
    /// A message lying on the picture: solid, so it can be read on anything.
    static let juktoCard   = pair(dark: rgb(0x1a2337), light: rgb(0xffffff))
    /// Behind the video before there is a picture, and at its edges.
    static let juktoStage  = rgbColor(0x0b1424)
    private static func rgbColor(_ hex: Int) -> Color { Color(nsColor: rgb(hex)) }
}

// MARK: - Themes
/// Two looks, after the design: Dark (deep-navy glass: the desktop shows through, blurred) and Light (frosted glass).
/// Stored in the light / dark "appearance" key, which the day-night switch flips too.
enum JuktoTheme: String, CaseIterable, Identifiable {
    case dark, light
    var id: String { rawValue }
    var title: String { self == .dark ? L("Dark") : L("Light") }
    var isGlass: Bool { true }
    var isDark: Bool { self == .dark }

    @MainActor static var current: JuktoTheme {
        let mode = UserDefaults.standard.string(forKey: JuktoConstants.Keys.appearance) ?? "dark"
        let dark = mode == "dark" || (mode == "system"
            && NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        return dark ? .dark : .light
    }

    func apply() { UserDefaults.standard.set(isDark ? "dark" : "light", forKey: JuktoConstants.Keys.appearance) }
}

/// Interface animations; nil (no animation) when animations are turned off in Settings or macOS.
enum JuktoAnimation {
    static var pill: Animation?  { JuktoMotion.enabled ? .easeInOut(duration: 0.2) : nil }
    static var range: Animation? { JuktoMotion.enabled ? .spring(response: 0.35, dampingFraction: 0.8) : nil }
    static var tab: Animation?   { JuktoMotion.enabled ? .easeInOut(duration: 0.2) : nil }
}

// MARK: - Motion and transparency switches
/// Settings → Appearance (and the macOS accessibility settings): animations and see-through glass can be turned off.
enum JuktoMotion {
    static var enabled: Bool {
        !UserDefaults.standard.bool(forKey: JuktoConstants.Keys.reduceMotion)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    static var transparent: Bool {
        !UserDefaults.standard.bool(forKey: JuktoConstants.Keys.opaqueWindow)
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    /// The press: a barely visible, short dip (cheap: a scale on the GPU, no re-layout).
    static let press = Animation.easeOut(duration: 0.12)
}

// MARK: - Surfaces
/// Corners are continuous (G2) everywhere, and elements inside another use its radius minus their inset.
enum JuktoGlass {
    /// The rim of a glass object: a bright edge at the top fading out, a faint dark edge at the bottom.
    static func rim(_ scheme: ColorScheme, strong: Bool = false) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: Color.white.opacity(scheme == .dark ? (strong ? 0.45 : 0.22) : 0.95), location: 0),
            .init(color: Color.white.opacity(0), location: 0.45),
            .init(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.06), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }
}

/// The body of a control, in any shape: a flat, quiet surface, or the accent blue when prominent.
struct GlassBody<S: InsettableShape>: View {
    let shape: S
    var prominent = false
    var body: some View { shape.fill(prominent ? Color.juktoBlue : Color.juktoRaise) }
}

// MARK: - Hover: a glass rim catching the light
/// While the pointer is on a control, a soft single-colour light travels slowly and smoothly around its edge,
/// for as long as the pointer stays; it fades out when the pointer leaves. Only the hovered control animates.
struct GlassRim<S: InsettableShape>: ViewModifier {
    let shape: S
    @State private var hovering = false
    @State private var angle = 0.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @AppStorage(JuktoConstants.Keys.reduceMotion) private var reduceMotion = false

    func body(content: Content) -> some View {
        content.overlay {
            if hovering {
                // The light is a gradient square turned by rotationEffect (a plain GPU transform, so the motion is
                // perfectly even) and cut to the control's 1 pt rim by a mask: nothing is re-drawn while it turns.
                GeometryReader { geo in
                    let d = hypot(geo.size.width, geo.size.height)
                    let light = Color.white.opacity(scheme == .dark ? 0.42 : 0.55)
                    AngularGradient(stops: [.init(color: .clear, location: 0),
                                            .init(color: light, location: 0.12),
                                            .init(color: .clear, location: 0.30),
                                            .init(color: .clear, location: 0.55),
                                            .init(color: light.opacity(0.5), location: 0.67),
                                            .init(color: .clear, location: 0.85),
                                            .init(color: .clear, location: 1)],
                                    center: .center)
                        .frame(width: d, height: d)
                        .rotationEffect(.degrees(angle))
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                        .mask(shape.strokeBorder(lineWidth: 1))
                }
                .allowsHitTesting(false)
                .transition(.opacity.animation(.easeInOut(duration: 0.4)))
            }
        }
        .onHover { h in
            guard isEnabled, !reduceMotion, JuktoMotion.enabled else { hovering = false; return }
            if h {
                hovering = true
                angle = 0
                withAnimation(.linear(duration: 5).repeatForever(autoreverses: false)) { angle = 360 }
            } else {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { angle = 0 }
                withAnimation(.easeInOut(duration: 0.4)) { hovering = false }
            }
        }
    }
}

extension View {
    func glassRim<S: InsettableShape>(_ shape: S) -> some View { modifier(GlassRim(shape: shape)) }
    func glassRim() -> some View { modifier(GlassRim(shape: Capsule(style: .continuous))) }
}

// MARK: - Progress
struct GlassProgressBar: View {
    var value: Double
    var tint: Color = .juktoBlue
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(Color.juktoLine)
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(height, geo.size.width * CGFloat(min(max(value, 0), 1))))
                    .opacity(value > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.25), value: value)
    }
}

// MARK: - Buttons
/// Text buttons of the sheets, panels and small windows.
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return configuration.label
            .font(.jukto(13, .semibold))
            .padding(.horizontal, 14).padding(.vertical, 7)
            .foregroundStyle(prominent ? Color.white : Color.juktoInk)
            .background(GlassBody(shape: shape, prominent: prominent))
            .glassRim(shape)
            .pressDip(configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// The controls under the picture: 52 pt high (44 in tight windows), 16 pt continuous corners.
struct BarButtonStyle: ButtonStyle {
    enum Look { case quiet, on, main }
    var look: Look = .quiet
    /// Square, for a lone symbol.
    var square = false
    var height: CGFloat = JuktoBar.height
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: height >= 50 ? 16 : 13, style: .continuous)
        return configuration.label
            .font(.jukto(look == .main ? 16 : 14, look == .main ? .bold : .semibold))
            .lineLimit(1)
            .padding(.horizontal, square ? 0 : (look == .main ? 22 : 16))
            .frame(width: square ? height : nil, height: height)
            .foregroundStyle(look == .quiet ? Color.juktoInk : Color.white)
            .background(shape.fill(look == .quiet ? Color.juktoRaise : Color.juktoBlue))
            .contentShape(shape)
            .glassRim(shape)
            .pressDip(configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Measures of the main window.
enum JuktoBar {
    static let height: CGFloat = 52
    static let smallHeight: CGFloat = 44
    static let header: CGFloat = 68
}

/// Symbols without a body (the downloads shelf): a quiet square appears under the pointer.
struct IconButtonStyle: ButtonStyle {
    var tint: Color = .juktoSub
    var size: CGFloat = 34
    func makeBody(configuration: Configuration) -> some View { Square(configuration: configuration, tint: tint, size: size) }

    private struct Square: View {
        let configuration: Configuration
        let tint: Color
        let size: CGFloat
        @State private var hovering = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovering ? Color.juktoInk : tint)
                .frame(width: size, height: size)
                .background(shape.fill(hovering ? Color.juktoRaise : .clear))
                .contentShape(shape)
                .pressDip(configuration.isPressed)
                .onHover { hovering = $0 }
        }
    }
}

/// Small options inside the panels: quiet, the chosen one blue; options the source doesn't reach at 35%.
struct ChoicePillStyle: ButtonStyle {
    var isSelected: Bool
    var isDimmed: Bool
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return configuration.label
            .font(.jukto(12, .semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.juktoInk)
            .background(GlassBody(shape: shape, prominent: isSelected))
            .glassRim(shape)
            .opacity(isDimmed ? 0.35 : 1)
            .pressDip(configuration.isPressed)
    }
}

/// A very small, short press: 1.5% smaller (none with animations off).
struct PressDip: ViewModifier {
    var pressed: Bool
    @AppStorage(JuktoConstants.Keys.reduceMotion) private var reduceMotion = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? 0.985 : 1)
            .brightness(pressed ? -0.03 : 0)
            .animation(reduceMotion ? nil : JuktoMotion.press, value: pressed)
    }
}
extension View {
    func pressDip(_ pressed: Bool) -> some View { modifier(PressDip(pressed: pressed)) }
}

struct ChoicePill: View {
    let title: String
    var symbol: String? = nil
    var isSelected: Bool
    var isDimmed = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol).symbolEffect(.bounce, value: isSelected)
                }
                Text(title)
            }
        }
        .buttonStyle(ChoicePillStyle(isSelected: isSelected, isDimmed: isDimmed))
    }
}

// MARK: - Segments
/// Video | Audio | Extras.
struct Segments<Value: Hashable>: View {
    let values: [Value]
    let title: (Value) -> String
    @Binding var selection: Value
    var height: CGFloat = JuktoBar.height
    @Namespace private var ns

    var body: some View {
        let inner = RoundedRectangle(cornerRadius: height >= 50 ? 12 : 10, style: .continuous)
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { v in
                let on = v == selection
                Button { withAnimation(JuktoAnimation.tab) { selection = v } } label: {
                    Text(title(v))
                        .font(.jukto(14, .semibold))
                        .lineLimit(1).fixedSize()
                        .foregroundStyle(on ? Color.juktoInk : Color.juktoSub)
                        .padding(.horizontal, height >= 50 ? 17 : 13)
                        .frame(height: height - 8)
                        .background {
                            if on { inner.fill(Color.juktoChosen).matchedGeometryEffect(id: "segment", in: ns) }
                        }
                        .contentShape(inner)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: height >= 50 ? 16 : 13, style: .continuous).fill(Color.juktoRaise))
    }
}

// MARK: - Popovers at the chosen text size
/// A popover is a window of its own, outside ZoomContainer: this draws its content at the same scale.
struct PopoverContent<Content: View>: View {
    @AppStorage(JuktoConstants.Keys.textScale) private var stored = 1.0
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        let s = JuktoZoom.clamp(stored)
        ScaledLayout(scale: s) {
            content.font(.jukto(13)).foregroundStyle(Color.juktoInk).scaleEffect(s, anchor: .topLeading)
        }
        .background(Color.juktoCard.padding(-60))          // past the edges: the popover's arrow gets the colour too
    }

    private struct ScaledLayout: Layout {
        let scale: Double
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
            return CGSize(width: size.width * scale, height: size.height * scale)
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
        }
    }
}
