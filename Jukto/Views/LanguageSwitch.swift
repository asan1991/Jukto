import SwiftUI

/// The small switch at the bottom of the window: EN · РУ · КЫ. In a narrow window only the current one is shown and a
/// click goes to the next. The same choice is in Settings → Language.
struct LanguageSwitch: View {
    var narrow: Bool
    private var now: AppLanguage { Localization.shared.language }

    var body: some View {
        let shape = Capsule(style: .continuous)
        HStack(spacing: 0) {
            if narrow {
                Button { Localization.shared.choose(now.next) } label: { cell(now, on: false) }
                    .buttonStyle(.plain)
                    .help(L("Language") + ": " + now.name)
                    .accessibilityLabel(L("Language")).accessibilityValue(now.name)
            } else {
                ForEach(AppLanguage.allCases) { l in
                    Button { Localization.shared.choose(l) } label: { cell(l, on: l == now) }
                        .buttonStyle(.plain)
                        .help(l.name)
                        .accessibilityLabel(l.name).accessibilityAddTraits(l == now ? .isSelected : [])
                }
            }
        }
        .padding(2)
        .background(shape.fill(Color.juktoRaise))
        .glassRim(shape)
        .fixedSize()
    }

    private func cell(_ l: AppLanguage, on: Bool) -> some View {
        Text(l.short).font(.jukto(10.5, .semibold))
            .foregroundStyle(on ? Color.white : Color.juktoSub)
            .frame(width: 27, height: 20)
            .background(Capsule(style: .continuous).fill(on ? Color.juktoBlue : .clear))
            .contentShape(Rectangle())
    }
}
