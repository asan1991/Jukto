import SwiftUI

/// Under the options: what is being saved, and what was saved before.
struct ShelfView: View {
    @EnvironmentObject var downloads: DownloadViewModel
    @State private var tab = Tab.downloads
    /// How many rows fit; more of them scroll.
    var rows: Int
    var narrow: Bool

    enum Tab: CaseIterable {
        case downloads, history
        var title: String { self == .downloads ? L("Downloads") : L("History") }
    }
    static let rowHeight: CGFloat = 52

    private var count: Int { tab == .downloads ? downloads.items.count : downloads.history.entries.count }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                ForEach(Tab.allCases, id: \.self) { t in
                    Button { tab = t } label: {
                        Text(t.title)
                            .font(.jukto(13, .semibold))
                            .foregroundStyle(tab == t ? Color.juktoInk : Color.juktoSub)
                            .frame(height: 38)
                            .overlay(alignment: .top) {
                                Rectangle().fill(tab == t ? Color.juktoBlue : .clear).frame(height: 2)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == t ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if tab == .downloads, downloads.items.contains(where: { $0.status.isFinished }) {
                    Button(L("Clear finished")) { downloads.clearFinished() }.buttonStyle(QuietLink())
                }
                if tab == .history, !downloads.history.entries.isEmpty {
                    Button(L("Clear history")) { downloads.history.clear() }.buttonStyle(QuietLink())
                }
            }
            if count == 0 {
                Text(tab == .downloads ? L("What you download appears here.") : L("Finished downloads are kept here."))
                    .font(.jukto(13, .medium)).foregroundStyle(Color.juktoSub)
                    .frame(maxWidth: .infinity, minHeight: 34, alignment: .topLeading)
            } else if rows > 0 {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if tab == .downloads { ForEach(downloads.items) { DownloadRow(item: $0, narrow: narrow) } }
                        else { ForEach(downloads.history.entries) { HistoryRow(entry: $0, narrow: narrow) } }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: Self.rowHeight * CGFloat(min(count, rows)))
                .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, narrow ? 16 : 24)
        .background(Color.juktoPanel)
        .overlay(alignment: .top) { Color.juktoLine.frame(height: 1) }
        .animation(JuktoAnimation.pill, value: min(count, rows))
        .onChange(of: downloads.items.count) { old, new in if new > old { tab = DesignPreview.scene == "history" ? .history : .downloads } }
        .onAppear { if DesignPreview.scene == "history" { tab = .history } }
    }
}

struct QuietLink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.jukto(12, .medium)).foregroundStyle(Color.juktoSub)
            .frame(height: 30).contentShape(Rectangle()).opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Cover · title · progress · figures · buttons. In a narrow window the figures go under the title.
private struct ShelfRow<Middle: View, Actions: View>: View {
    let cover: URL?
    let title: String
    let info: String
    var infoColor: Color = .juktoSub
    var mono = true
    var infoWidth: CGFloat = 264
    var narrow: Bool
    @ViewBuilder var middle: () -> Middle
    @ViewBuilder var actions: (_ hovering: Bool) -> Actions
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            ThumbnailView(url: cover)
            if narrow {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 10) {
                        name.frame(maxWidth: .infinity, alignment: .leading)
                        details.fixedSize(horizontal: mono, vertical: false)
                    }
                    middle()
                }
            } else {
                name.frame(minWidth: 160, idealWidth: 300, maxWidth: 300, alignment: .leading)
                middle().frame(maxWidth: .infinity)
                details.minimumScaleFactor(0.85).frame(width: infoWidth, alignment: .trailing)
            }
            // the same width in every row, so the bars line up
            HStack(spacing: 0) { actions(hovering) }.frame(width: narrow ? 68 : 102, alignment: .trailing)
        }
        .frame(height: ShelfView.rowHeight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var name: some View {
        Text(title).font(.jukto(14, .semibold)).foregroundStyle(Color.juktoInk).lineLimit(1).truncationMode(.tail).help(title)
    }
    private var details: some View {
        Text(info).font(mono ? .juktoMono(12.5) : .jukto(12.5, .medium)).foregroundStyle(infoColor).lineLimit(1)
    }
}

struct DownloadRow: View {
    @ObservedObject var item: DownloadItem
    @EnvironmentObject var downloads: DownloadViewModel
    var narrow: Bool

    var body: some View {
        ShelfRow(cover: item.metadata.thumbnail, title: item.metadata.title, info: info, infoColor: infoColor,
                 mono: item.status.isActive || item.status == .completed, narrow: narrow) {
            switch item.status {
            case .failed(let why):
                Text(Localization.shared.siteError(why)).font(.jukto(12.5, .medium)).foregroundStyle(Color.juktoCoral).lineLimit(narrow ? 1 : 2)
                    .frame(maxWidth: .infinity, alignment: .leading).help(why)
            case .cancelled: Color.clear.frame(height: 1)
            case .completed: GlassProgressBar(value: 1, tint: .juktoSuccess)
            case .downloading where item.progress < 0.005: WaitingBar()                 // no figures yet
            default: GlassProgressBar(value: item.progress)
            }
        } actions: { hovering in
            switch item.status {
            case .queued, .downloading, .compressing:
                Button { downloads.cancel(item) } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).help(L("Cancel")).accessibilityLabel(L("Cancel"))
            case .completed:
                Group {
                    if !narrow { linkButton }
                    Button { downloads.remove(item) } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle()).help(L("Remove from the list (the file stays)")).accessibilityLabel(L("Remove from the list"))
                }
                .opacity(hovering ? 1 : 0)
                if let url = item.outputURL {
                    Button { downloads.reveal(url) } label: { Image(systemName: "folder") }
                        .buttonStyle(IconButtonStyle()).help(L("Show in Finder")).accessibilityLabel(L("Show in Finder"))
                }
            case .failed, .cancelled:
                Button { downloads.remove(item) } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).help(L("Remove from the list")).accessibilityLabel(L("Remove from the list"))
                Button { downloads.retry(item) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(IconButtonStyle(tint: .juktoInk)).help(L("Try again")).accessibilityLabel(L("Try again"))
            }
        }
        .onTapGesture(count: 2) { if let url = item.outputURL { NSWorkspace.shared.open(url) } }
        .contextMenu {
            if let url = item.outputURL {
                Button(L("Open")) { NSWorkspace.shared.open(url) }
                Button(L("Show in Finder")) { downloads.reveal(url) }
                Divider()
            }
            Button(L("Open Its Page and Copy the Link")) { downloads.openSource(item.metadata.originalURL) }
            Button(L("Remove from the List")) { downloads.remove(item) }
        }
    }

    private var linkButton: some View {
        Button { downloads.openSource(item.metadata.originalURL) } label: { Image(systemName: "link") }
            .buttonStyle(IconButtonStyle()).help(L("Open its page in the browser and copy the link")).accessibilityLabel(L("Open its page"))
    }

    private var infoColor: Color {
        switch item.status {
        case .failed: .juktoCoral
        default: .juktoSub
        }
    }

    private var info: String {
        switch item.status {
        case .queued: return L("Waiting")
        case .downloading:
            if item.progress >= 0.99 { return L("Finishing") }
            // percent (or, when the total is unknown, the size so far) · speed · time left: always something to show
            var parts: [String] = []
            if item.progress >= 0.005 { parts.append(String(format: "%.0f%%", item.progress * 100)) }
            else if !item.sizeText.isEmpty { parts.append(item.sizeText) }
            if !item.speed.isEmpty { parts.append(item.speed) }
            if !item.eta.isEmpty { parts.append(L("{0} left", item.eta)) }
            if !parts.isEmpty { return parts.joined(separator: " · ") }
            return item.phaseNote ?? (item.options.clipRange != nil ? L("Cutting the clip") : L("Starting"))
        case .compressing: return String(format: "%@ · %.0f%%", item.phaseNote ?? L("Working"), item.progress * 100)
        case .completed: return [L("Saved"), item.savedBytes.map { sizeText($0) }].compactMap { $0 }.joined(separator: " · ")
        case .failed: return L("Failed")
        case .cancelled: return L("Cancelled")
        }
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    @EnvironmentObject var downloads: DownloadViewModel
    var narrow: Bool
    @State private var exists = true

    var body: some View {
        ShelfRow(cover: entry.thumbnail.flatMap(URL.init(string:)), title: entry.title,
                 info: entry.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Localization.shared.language.locale)), mono: false, infoWidth: 180, narrow: narrow) {
            Text("\(entry.platform.displayName)  ·  \(entry.format.uppercased())" + (exists ? "" : "  ·  " + L("moved or deleted")))
                .font(.jukto(12.5, .medium)).foregroundStyle(Color.juktoSub).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        } actions: { hovering in
            Group {
                if !narrow, let src = entry.sourceURL.flatMap(URL.init(string:)) {
                    Button { downloads.openSource(src) } label: { Image(systemName: "link") }
                        .buttonStyle(IconButtonStyle()).help(L("Open its page in the browser and copy the link")).accessibilityLabel(L("Open its page"))
                }
                Button { downloads.history.remove(entry) } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).help(L("Remove from the history (the file stays)")).accessibilityLabel(L("Remove from the history"))
            }
            .opacity(hovering ? 1 : 0)
            Button { downloads.reveal(URL(fileURLWithPath: entry.path)) } label: { Image(systemName: "folder") }
                .buttonStyle(IconButtonStyle()).help(L("Show in Finder")).accessibilityLabel(L("Show in Finder"))
                .disabled(!exists).opacity(exists ? 1 : 0.3)
        }
        .onTapGesture(count: 2) { if exists { NSWorkspace.shared.open(URL(fileURLWithPath: entry.path)) } }
        .task(id: entry.path) { exists = FileManager.default.fileExists(atPath: entry.path) }
    }
}

/// Working, with no figure yet: a short piece running along the bar.
private struct WaitingBar: View {
    @State private var on = false
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * 0.25
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(Color.juktoLine)
                Capsule(style: .continuous).fill(Color.juktoBlue).frame(width: w)
                    .offset(x: JuktoMotion.enabled ? (on ? geo.size.width : -w) : 0)
            }
            .clipShape(Capsule(style: .continuous))
        }
        .frame(height: 6)
        .onAppear {
            guard JuktoMotion.enabled else { return }
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: false)) { on = true }
        }
    }
}

// MARK: - The last line of the window
/// Where files go, the Chrome button, the versions (a click looks for a newer one), the author, light and dark.
struct FooterView: View {
    @EnvironmentObject var main: MainViewModel
    @EnvironmentObject var updates: UpdateService
    @EnvironmentObject var monitor: ClipboardMonitor
    @Environment(\.openSettings) private var openSettings
    var narrow: Bool

    var body: some View {
        HStack(spacing: 14) {
            Button { main.chooseDirectory() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                    Text(main.saveDirectory.lastPathComponent).lineLimit(1).truncationMode(.middle)
                }
            }
            .help(L("Files are saved to {0}. Click to choose another folder.", main.saveDirectory.path))
            if monitor.isRunning, !narrow {
                Image(systemName: "doc.on.clipboard").foregroundStyle(Color.juktoSub).help(L("Watching the clipboard for links"))
            }
            Spacer(minLength: 0)
            // Puts the Jukto browser extension into Chrome (Services/ChromeExtension.swift).
            Button { ChromeExtension.install() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "puzzlepiece.extension")
                    if !narrow { Text(L("Add to Chrome")) }
                }
            }
            .help(L("Install the Jukto button for videos in Chrome"))
            .accessibilityLabel(L("Add to Chrome"))
            // The versions: a click checks for a newer one.
            Button { Task { await updates.check(silent: false) } } label: {
                HStack(spacing: 5) {
                    if updates.isChecking { ProgressView().controlSize(.mini) }
                    Text(updates.currentVersion.map { "yt-dlp \($0)" } ?? "yt-dlp").font(.juktoMono(11))
                }
            }
            .disabled(updates.isChecking || updates.isUpdating)
            .help(L("Check for updates"))
            Button { Task { await updates.checkApp() } } label: { Text("Jukto \(JuktoConstants.appVersion)").font(.juktoMono(11)) }
                .disabled(updates.isChecking || updates.isUpdating)
                .help(L("Check GitHub for a newer Jukto"))
            if !narrow {
                Link(JuktoConstants.author, destination: JuktoConstants.telegramURL).help(L("Jukto on Telegram"))
            }
            LanguageSwitch(narrow: narrow)
            DayNightToggle()
        }
        .buttonStyle(FooterLink())
        .font(.jukto(12, .medium))
        .foregroundStyle(Color.juktoSub)
        .padding(.horizontal, narrow ? 16 : 24)
        .frame(height: 38)
        .background(Color.juktoPanel)
        .overlay(alignment: .top) { Color.juktoLine.frame(height: 1) }
        .onAppear { if DesignPreview.scene == "settings" { openSettings() } }
    }
}

private struct FooterLink: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(configuration: configuration) }
    private struct Look: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .foregroundStyle(hovering ? Color.juktoInk : Color.juktoSub)
                .frame(height: 30).contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.6 : 1)
                .onHover { inside in
                    hovering = inside
                    if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                }
        }
    }
}
