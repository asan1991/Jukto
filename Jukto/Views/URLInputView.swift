import SwiftUI

struct URLInputView: View {
    @EnvironmentObject var main: MainViewModel
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GlassCard(padding: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "link").foregroundStyle(.secondary)
                    TextField("https://www.youtube.com/watch?v=...", text: $main.urlText)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit { main.analyze(userInitiated: true) }
                    if !main.urlText.isEmpty {
                        Button { main.reset() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                    }
                }
                .font(.jukto(13))
                .padding(.horizontal, 12).padding(.vertical, 8)
                // a recessed glass well, concentric with the card (18 − 8 = 10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(scheme == .dark ? Color.black.opacity(0.25) : Color.white.opacity(0.6)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JuktoGlass.border(scheme)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(
                    LinearGradient(colors: [Color.black.opacity(scheme == .dark ? 0.35 : 0.08), .clear, Color.white.opacity(scheme == .dark ? 0.10 : 0.8)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))

                Button { main.paste() } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    .buttonStyle(PillButtonStyle(squared: true))

                Button { main.analyze(userInitiated: true) } label: {
                    if main.isAnalyzing { ProgressView().controlSize(.small).frame(width: 52) }
                    else { Text("Analyze") }
                }
                .buttonStyle(PillButtonStyle(prominent: true, squared: true))
                .disabled(main.urlText.trimmingCharacters(in: .whitespaces).isEmpty || main.isAnalyzing)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: JuktoConstants.cardRadius, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                .opacity(main.isDropTargeted ? 1 : 0)
        }
        .animation(JuktoAnimation.pill, value: main.isDropTargeted)
        .onDrop(of: [.url, .plainText], isTargeted: $main.isDropTargeted) { main.handleDrop($0) }
    }
}
