import SwiftUI

/// Minimal day / night switch: a slim capsule with a sliding sun / moon knob.
/// The first click leaves "follow macOS" and fixes the theme to light or dark.
struct DayNightToggle: View {
    @AppStorage(JuktoConstants.Keys.appearance) private var mode = "system"
    @Environment(\.colorScheme) private var scheme

    private var isDark: Bool { mode == "dark" || (mode == "system" && scheme == .dark) }

    var body: some View {
        Button { mode = isDark ? "light" : "dark" } label: {
            ZStack(alignment: isDark ? .trailing : .leading) {
                Capsule(style: .continuous).fill(Color.juktoRaise)
                // the knob: a small glass bead
                Circle()
                    .fill(RadialGradient(colors: [Color.white.opacity(isDark ? 0.55 : 1), Color.white.opacity(isDark ? 0.22 : 0.85)],
                                         center: UnitPoint(x: 0.35, y: 0.3), startRadius: 1, endRadius: 14))
                    .overlay(Circle().strokeBorder(JuktoGlass.rim(isDark ? .dark : .light, strong: true), lineWidth: 1))
                    .shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5)
                    .overlay(
                        Image(systemName: isDark ? "moon.fill" : "sun.max.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isDark ? Color.white : Color.orange)
                    )
                    .frame(width: 20, height: 20)
                    .padding(2)
            }
            .frame(width: 48, height: 24)
            .animation(JuktoMotion.enabled ? .easeInOut(duration: 0.18) : nil, value: isDark)
            .contentShape(Capsule())
            .glassRim(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(isDark ? L("Switch to light theme") : L("Switch to dark theme"))
        .accessibilityLabel(L("Day and night theme"))
    }
}
