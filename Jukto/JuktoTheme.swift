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

// MARK: - Themes
/// Two looks, after the design: Dark (deep-navy glass: the desktop shows through, blurred) and Light (frosted glass).
/// Stored in the light / dark "appearance" key, which the day-night switch flips too.
enum JuktoTheme: String, CaseIterable, Identifiable {
    case dark, light
    var id: String { rawValue }
    var title: String { self == .dark ? "Dark" : "Light" }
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

// MARK: - Matte glass tokens
/// Corner radii follow the macOS 26/27 guidance: controls are capsules or circles, cards are rounded rectangles
/// concentric with the window, and elements inside a card use the card radius minus their inset.
enum JuktoGlass {
    static let slate = Color(red: 15/255, green: 23/255, blue: 42/255)
    /// Matte, slightly convex glass: lighter at the top, a touch darker at the bottom.
    static func fill(_ scheme: ColorScheme) -> LinearGradient {
        scheme == .dark
            ? LinearGradient(colors: [Color.white.opacity(0.13), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.50)], startPoint: .top, endPoint: .bottom)
    }
    /// Blue glass for the chosen options and the main buttons.
    static let blueFill = LinearGradient(colors: [Color(red: 0.36, green: 0.65, blue: 1.0), Color.accentColor],
                                         startPoint: .top, endPoint: .bottom)
    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12) : slate.opacity(0.10)
    }
    /// The rim of a glass object: a bright edge at the top fading out, a faint dark edge at the bottom.
    static func rim(_ scheme: ColorScheme, strong: Bool = false) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: Color.white.opacity(scheme == .dark ? (strong ? 0.45 : 0.22) : 0.95), location: 0),
            .init(color: Color.white.opacity(0), location: 0.45),
            .init(color: Color.black.opacity(scheme == .dark ? 0.25 : 0.06), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }
    static func quiet(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : slate.opacity(0.06)
    }
    static func highlight(_ scheme: ColorScheme) -> LinearGradient { rim(scheme) }
    static let accentGlow = Color.accentColor.opacity(0.30)
}

/// The glass body of a control, in any shape: matte fill, rim light, and blue glass when prominent.
struct GlassBody<S: InsettableShape>: View {
    let shape: S
    var prominent = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        shape.fill(prominent ? AnyShapeStyle(JuktoGlass.blueFill) : AnyShapeStyle(JuktoGlass.fill(scheme)))
            .overlay(shape.strokeBorder(prominent ? Color.white.opacity(0.0) : JuktoGlass.border(scheme), lineWidth: 1))
            .overlay(shape.strokeBorder(JuktoGlass.rim(scheme, strong: prominent), lineWidth: 1))
    }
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

// MARK: - Glass card
/// Inner glass card, concentric with the window: a matte layer with a thin rim, no shadow (cheap to draw).
struct GlassCard<Content: View>: View {
    var radius: CGFloat
    var padding: CGFloat
    let content: Content

    init(radius: CGFloat = JuktoConstants.cardRadius, padding: CGFloat = 14,
         @ViewBuilder content: () -> Content) {
        self.radius = radius; self.padding = padding; self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { GlassSurface(radius: radius) }
    }
}

struct GlassSurface: View {
    var radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.55))
            .overlay(shape.strokeBorder(JuktoGlass.border(scheme), lineWidth: 1))
            .overlay(shape.strokeBorder(JuktoGlass.rim(scheme), lineWidth: 1))
    }
}

// MARK: - Progress
struct GlassProgressBar: View {
    var value: Double
    var tint: Color = .accentColor
    var height: CGFloat = 6
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                Capsule(style: .continuous)
                    .fill(tint.gradient)
                    .frame(width: max(height, geo.size.width * CGFloat(min(max(value, 0), 1))))
                    .opacity(value > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.25), value: value)
    }
}

// MARK: - Buttons
struct PillButtonStyle: ButtonStyle {
    var prominent = false
    var tint: Color = .accentColor
    /// The main call to action (Download): a little larger, with a soft blue glow.
    var large = false
    /// Rounded rectangle concentric with its card (card radius 18 − inset 8 = 10) instead of a capsule:
    /// the Paste / Analyze buttons beside the link field.
    var squared = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: squared ? 10 : 100, style: .continuous)
        return configuration.label
            .font(.jukto(13, large ? .semibold : .medium))
            .padding(.horizontal, large ? 20 : 14).padding(.vertical, large ? 9 : 7)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(GlassBody(shape: shape, prominent: prominent))
            .shadow(color: prominent && isEnabled ? tint.opacity(large ? 0.32 : 0.22) : .clear, radius: large ? 7 : 4, y: 2)
            .glassRim(shape)
            .pressDip(configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// Round 28 pt glass buttons (copy link, show file, delete).
struct IconButtonStyle: ButtonStyle {
    var tint: Color = .secondary
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.jukto(12, .medium))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(GlassBody(shape: Circle()))
            .glassRim(Circle())
            .pressDip(configuration.isPressed)
    }
}

/// Option pills: matte glass capsules; the chosen one blue glass with a soft glow; options above the source's
/// resolution at 35%.
struct ChoicePillStyle: ButtonStyle {
    var isSelected: Bool
    var isDimmed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.jukto(12, .medium))
            .padding(.horizontal, 14).padding(.vertical, 5)
            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.88))
            .background(GlassBody(shape: Capsule(style: .continuous), prominent: isSelected))
            .shadow(color: isSelected ? JuktoGlass.accentGlow : .clear, radius: 4, y: 2)
            .glassRim()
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

// MARK: - Segmented glass tabs
struct GlassTabs: View {
    let titles: [String]
    @Binding var selection: Int
    @Namespace private var ns
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(titles.indices, id: \.self) { i in
                Button { withAnimation(JuktoMotion.enabled ? JuktoAnimation.tab : nil) { selection = i } } label: {
                    Text(titles[i])
                        .font(.jukto(12, .medium))
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .foregroundStyle(selection == i ? Color.white : Color.secondary)
                        .background {
                            if selection == i {
                                GlassBody(shape: Capsule(style: .continuous), prominent: true)
                                    .matchedGeometryEffect(id: "tab", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(GlassBody(shape: Capsule(style: .continuous)))
    }
}
