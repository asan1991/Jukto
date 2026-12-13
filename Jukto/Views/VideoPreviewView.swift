import SwiftUI

struct PlatformBadge: View {
    let platform: Platform
    @Environment(\.colorScheme) private var scheme
    private var youTubeText: Color {
        scheme == .dark ? Color(red: 248/255, green: 113/255, blue: 113/255) : Color(red: 220/255, green: 38/255, blue: 38/255)
    }
    var body: some View {
        Label(platform.displayName, systemImage: platform.symbol)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(platform == .youtube ? youTubeText : platform.tint)
            .background(Capsule(style: .continuous)
                .fill(platform == .youtube ? Color(red: 239/255, green: 68/255, blue: 68/255).opacity(0.15) : platform.tint.opacity(0.14)))
    }
}

struct ThumbnailView: View {
    let url: URL?
    var width: CGFloat = 176
    var radius: CGFloat = 12
    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let img): img.resizable().scaledToFill()
            default: Rectangle().fill(Color.primary.opacity(0.06))
                    .overlay(Image(systemName: "film").foregroundStyle(.tertiary))
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct VideoPreviewView: View {
    let metadata: VideoMetadata
    var body: some View {
        GlassCard(padding: 14) {
            HStack(alignment: .top, spacing: 16) {
                ThumbnailView(url: metadata.thumbnail)
                    .overlay(alignment: .bottomTrailing) {
                        if let d = metadata.duration {
                            Text(d.timecode)
                                .font(.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.75)))
                                .foregroundStyle(.white).padding(6)
                        }
                    }
                VStack(alignment: .leading, spacing: 6) {
                    PlatformBadge(platform: metadata.platform)
                    Text(metadata.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    if let u = metadata.uploader { Text(u).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                    if let h = metadata.maxHeight { Text("Up to \(qualityName(h))").font(.system(size: 12)).foregroundStyle(.tertiary) }
                }
                Spacer(minLength: 0)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// 2160 → "4K", 4320 → "8K", 1080 → "1080p".
func qualityName(_ height: Int) -> String {
    switch height {
    case 8640...: return "16K"
    case 4320...: return "8K"
    case 2880...: return "5K"
    case 2160...: return "4K"
    default: return "\(height)p"
    }
}
