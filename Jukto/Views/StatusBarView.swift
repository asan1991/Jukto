import SwiftUI
import AppKit

struct StatusBarView: View {
    @EnvironmentObject var downloads: DownloadViewModel
    @EnvironmentObject var updates: UpdateService
    @EnvironmentObject var monitor: ClipboardMonitor

    var body: some View { bar }

    private var bar: some View {
        HStack(spacing: 10) {
            Circle().fill(downloads.activeCount > 0 ? Color.accentColor : Color.juktoSuccess).frame(width: 8, height: 8)
                .shadow(color: (downloads.activeCount > 0 ? Color.accentColor : Color.juktoSuccess).opacity(0.6), radius: 3)
            Text(downloads.activeCount > 0 ? "\(downloads.activeCount) active" : "Ready")
            if monitor.isRunning {
                Image(systemName: "doc.on.clipboard").foregroundStyle(.tertiary).help("Watching the clipboard for links")
            }
            Spacer()
            // Puts the Jukto browser extension into Chrome (Services/ChromeExtension.swift).
            Button { ChromeExtension.install() } label: {
                ViewThatFits(in: .horizontal) {      // narrow window: the icon alone
                    Label("Add to Chrome", systemImage: "puzzlepiece.extension.fill").fixedSize()
                    Image(systemName: "puzzlepiece.extension.fill")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .help("Install the Jukto button for videos in Chrome")
            .onHover { inside in
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            Group {

            // yt-dlp version — click to check for updates
            Button {
                Task { await updates.check(silent: false) }
            } label: {
                HStack(spacing: 4) {
                    if updates.isChecking { ProgressView().controlSize(.mini) }
                    Text(updates.currentVersion.map { "yt-dlp \($0)" } ?? "yt-dlp")
                }
            }
            .buttonStyle(.plain)
            .disabled(updates.isChecking || updates.isUpdating)
            .help("Check for updates")

            // Jukto's own version — click to look for a newer Jukto on GitHub
            Button {
                Task { await updates.checkApp() }
            } label: {
                Text("· Jukto v\(JuktoConstants.appVersion)")
            }
            .buttonStyle(.plain)
            .disabled(updates.isChecking || updates.isUpdating)
            .help("Check GitHub for a newer Jukto")

            // Clickable attribution — opens the Telegram link
            Link(destination: JuktoConstants.telegramURL) {
                Text("· Made by \(JuktoConstants.author)")
                    .fontWeight(.semibold)
                    .underline(false)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .onHover { inside in
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            }
            .font(.juktoMono(11))
        }
        .font(.jukto(11, .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .overlay(alignment: .top) { Divider().opacity(0.5) }
    }
}
