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

enum JuktoAnimation {
    static let pill  = Animation.easeInOut(duration: 0.2)
    static let range = Animation.spring(response: 0.35, dampingFraction: 0.8)
    static let tab   = Animation.easeInOut(duration: 0.2)
}

// MARK: - Liquid Glass tokens (from the design spec)
enum JuktoGlass {
    /// The inactive pill / field fill: white 8% on dark, slate 6% on light.
    static func quiet(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color(red: 15/255, green: 23/255, blue: 42/255).opacity(0.06)
    }
    static func border(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.12) : Color(red: 15/255, green: 23/255, blue: 42/255).opacity(0.08)
    }
    /// The thin mirror highlight along the top edge (inset 0 1px 0).
    static func highlight(_ scheme: ColorScheme) -> LinearGradient {
        LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.14 : 0.7), .clear],
                       startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.18))
    }
    static let accentGlow = Color.accentColor.opacity(0.38)
}

// MARK: - Hover effects
/// On hover, light runs once around a button's edge, like a glass rim catching the light, then the rim stays softly lit.
struct GlassRim: ViewModifier {
    var radius: CGFloat
    @State private var hovering = false
    @State private var angle = 0.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let glint = Color.white.opacity(scheme == .dark ? 0.85 : 1)
        content
            .overlay {
                shape.strokeBorder(
                    AngularGradient(colors: [.clear, glint, Color.accentColor.opacity(0.55), .clear, .clear,
                                             glint.opacity(0.6), .clear],
                                    center: .center, angle: .degrees(angle)),
                    lineWidth: 1.2)
                    .opacity(hovering ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .shadow(color: hovering ? Color.white.opacity(scheme == .dark ? 0.10 : 0.35) : .clear, radius: 6)
            .onHover { h in
                guard isEnabled else { hovering = false; return }
                withAnimation(.easeOut(duration: 0.25)) { hovering = h }
                if h { withAnimation(.easeInOut(duration: 1.1)) { angle += 360 } }
            }
    }
}

extension View {
    func glassRim(radius: CGFloat = 100) -> some View { modifier(GlassRim(radius: radius)) }
}

/// A soft light that follows the pointer over the window (matte glass lit from behind the cursor).
struct CursorGlow: View {
    var location: CGPoint?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { _ in
            if let p = location {
                RadialGradient(colors: [Color.white.opacity(scheme == .dark ? 0.075 : 0.35),
                                        Color.accentColor.opacity(scheme == .dark ? 0.035 : 0.05), .clear],
                               center: .center, startRadius: 0, endRadius: 190)
                    .frame(width: 380, height: 380)
                    .position(p)
                    .blendMode(scheme == .dark ? .plusLighter : .normal)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(.easeOut(duration: 0.18), value: location)
    }
}

// MARK: - Glass card
/// Inner glass card: 16 pt radius, white 6% (dark) / white 55% (light), 1 pt border and a top highlight.
struct GlassCard<Content: View>: View {
    var radius: CGFloat
    var padding: CGFloat
    let content: Content
    @Environment(\.colorScheme) private var scheme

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
            .overlay(shape.strokeBorder(JuktoGlass.highlight(scheme), lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.10 : 0.04), radius: 6, x: 0, y: 3)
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
    /// The big call to action (Download): a little larger, with the blue glow.
    var large = false
    /// Rounded rectangle (12 pt) instead of a capsule: the Paste / Analyze buttons beside the link field.
    var squared = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: squared ? 12 : 100, style: .continuous)
        return configuration.label
            .font(.jukto(13, large ? .semibold : .medium))
            .padding(.horizontal, large ? 20 : 14).padding(.vertical, large ? 9 : 7)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(shape.fill(prominent ? AnyShapeStyle(tint) : AnyShapeStyle(JuktoGlass.quiet(scheme))))
            .overlay(shape.strokeBorder(prominent ? Color.clear : JuktoGlass.border(scheme)))
            .overlay(shape.strokeBorder(JuktoGlass.highlight(scheme)).opacity(prominent ? 0.6 : 1))
            .shadow(color: prominent && isEnabled ? tint.opacity(large ? 0.40 : 0.38) : .clear,
                    radius: large ? 8 : 5, y: large ? 4 : 2)
            .glassRim(radius: squared ? 12 : 100)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(!isEnabled ? 0.45 : (configuration.isPressed ? 0.85 : 1))
            .animation(JuktoAnimation.pill, value: configuration.isPressed)
    }
}

/// Round 28 pt glass buttons (copy link, show file, delete).
struct IconButtonStyle: ButtonStyle {
    var tint: Color = .secondary
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.jukto(12, .medium))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(Circle().fill(JuktoGlass.quiet(scheme).opacity(configuration.isPressed ? 2 : 1)))
            .overlay(Circle().strokeBorder(JuktoGlass.border(scheme)))
            .overlay(Circle().strokeBorder(JuktoGlass.highlight(scheme)))
            .glassRim(radius: 14)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(JuktoAnimation.pill, value: configuration.isPressed)
    }
}

/// Option pills: 12 pt medium; the chosen one solid system blue with a soft blue glow,
/// the others quiet glass; options above the source's resolution at 35%.
struct ChoicePillStyle: ButtonStyle {
    var isSelected: Bool
    var isDimmed: Bool
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.jukto(12, .medium))
            .padding(.horizontal, 14).padding(.vertical, 5)
            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.88))
            .background(Capsule(style: .continuous)
                .fill(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(JuktoGlass.quiet(scheme))))
            .shadow(color: isSelected ? JuktoGlass.accentGlow : .clear, radius: 5, y: 2)
            .glassRim()
            .opacity(isDimmed ? 0.35 : (configuration.isPressed ? 0.8 : 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(JuktoAnimation.pill, value: isSelected)
            .animation(JuktoAnimation.pill, value: configuration.isPressed)
    }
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
                Button { withAnimation(JuktoAnimation.tab) { selection = i } } label: {
                    Text(titles[i])
                        .font(.jukto(12, .medium))
                        .padding(.horizontal, 14).padding(.vertical, 5)
                        .foregroundStyle(selection == i ? Color.white : Color.secondary)
                        .background {
                            if selection == i {
                                Capsule(style: .continuous)
                                    .fill(Color.accentColor)
                                    .shadow(color: JuktoGlass.accentGlow, radius: 5, y: 2)
                                    .matchedGeometryEffect(id: "tab", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(JuktoGlass.quiet(scheme)))
        .overlay(Capsule(style: .continuous).strokeBorder(JuktoGlass.border(scheme)))
    }
}
