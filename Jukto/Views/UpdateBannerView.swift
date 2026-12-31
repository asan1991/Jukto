import SwiftUI

struct UpdateBannerView: View {
    @EnvironmentObject var updates: UpdateService

    private var visible: Bool {
        updates.updateAvailable || updates.isUpdating || updates.errorMessage != nil || updates.statusMessage != nil
            || updates.stagedAppVersion != nil
    }

    var body: some View {
        if visible {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.jukto(13, .semibold)).foregroundStyle(Color.juktoInk)
                    if let d = detail { Text(d).font(.jukto(12)).foregroundStyle(Color.juktoSub) }
                }
                Spacer()
                if updates.isUpdating, let p = updates.appDownloadProgress {
                    HStack(spacing: 6) {
                        ProgressView(value: p).frame(width: 90)
                        Text("\(Int((p * 100).rounded()))%").font(.juktoMono(11)).foregroundStyle(.secondary)
                    }
                } else if updates.isUpdating {
                    ProgressView().controlSize(.small)
                } else if updates.stagedAppVersion != nil {
                    Button(L("Restart Now")) { updates.restartToUpdate() }
                        .buttonStyle(PillButtonStyle(prominent: true))
                } else if updates.updateAvailable {
                    Button(L("Update")) { Task { await updates.updateAll() } }
                        .buttonStyle(PillButtonStyle(prominent: true))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.juktoCard))
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private var icon: String {
        if updates.errorMessage != nil { return "exclamationmark.triangle.fill" }
        if updates.stagedAppVersion != nil { return "arrow.clockwise.circle.fill" }
        if updates.updateAvailable || updates.isUpdating { return "arrow.down.circle.fill" }
        return "checkmark.circle.fill"
    }
    private var tint: Color {
        if updates.errorMessage != nil { return .juktoCoral }
        if updates.updateAvailable || updates.isUpdating || updates.stagedAppVersion != nil { return .juktoBlue }
        return .juktoSuccess
    }
    private var title: String {
        if let e = updates.errorMessage { return e }
        if updates.isUpdating { return updates.statusMessage ?? L("Updating…") }
        if let v = updates.stagedAppVersion { return L("Jukto {0} is ready", v) }
        if updates.updateAvailable { return L("Updates available") }
        return updates.statusMessage ?? ""
    }
    private var detail: String? {
        if updates.stagedAppVersion != nil, !updates.isUpdating {
            return L("Restart to use it now, or it installs by itself when you quit Jukto.")
        }
        guard updates.updateAvailable, !updates.isUpdating else { return nil }
        var parts: [String] = []
        if updates.appUpdateAvailable, let l = updates.latestAppVersion {
            parts.append("Jukto \(JuktoConstants.appVersion) → \(l)")
        }
        if updates.ytdlpUpdateAvailable, let c = updates.currentVersion, let l = updates.latestVersion {
            parts.append("yt-dlp \(c) → \(l)")
        }
        if updates.ffmpegUpdateAvailable, let l = updates.latestFFmpeg {
            parts.append("ffmpeg → \(l)")
        }
        return parts.joined(separator: "  ·  ")
    }
}
