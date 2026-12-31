import SwiftUI

/// Popover content: paste URL → analyze → configure → download.
struct MenuBarView: View {
    @EnvironmentObject var downloads: DownloadViewModel
    @StateObject private var vm = MainViewModel()

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 20, height: 20)
                Text("Jukto").font(.jukto(15, .semibold))
                Spacer()
                Button { MainWindow.show() } label: { Image(systemName: "macwindow") }
                    .buttonStyle(IconButtonStyle()).help(L("Open Jukto"))
            }

            if let md = vm.metadata { configure(md) } else { input }

            let live = downloads.items.filter { !$0.status.isFinished }.prefix(3)
            if !live.isEmpty {
                VStack(spacing: 8) { ForEach(Array(live)) { MiniRow(item: $0) } }
            }
        }
        .padding(14)
        .frame(width: 350)
        .animation(JuktoAnimation.pill, value: vm.metadata)
        .onAppear {
            if vm.urlText.isEmpty, vm.metadata == nil,
               let s = NSPasteboard.general.string(forType: .string), let u = URLDetector.firstURL(in: s) {
                vm.urlText = u.absoluteString
            }
        }
    }

    private var input: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "link").foregroundStyle(.secondary)
                TextField(L("Paste a video link"), text: $vm.urlText).textFieldStyle(.plain).onSubmit { analyze() }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))

            HStack {
                Button { vm.paste(analyze: true) } label: { Label(L("Paste"), systemImage: "doc.on.clipboard") }
                    .buttonStyle(PillButtonStyle())
                Spacer()
                Button { analyze() } label: {
                    if vm.isAnalyzing { ProgressView().controlSize(.small).frame(width: 52) } else { Text(L("Analyze")) }
                }
                .buttonStyle(PillButtonStyle(prominent: true))
                .disabled(vm.urlText.trimmingCharacters(in: .whitespaces).isEmpty || vm.isAnalyzing)
            }
            if let e = vm.errorMessage {
                Text(Localization.shared.siteError(e)).font(.jukto(11)).foregroundStyle(Color.juktoCoral).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// A link with no particular video in it opens the page in the main window so a video can be chosen there.
    @MainActor private func analyze() {
        let text = vm.urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URLDetector.firstURL(in: text), !URLDetector.pointsToVideo(url) {
            let main = AppState.shared.main
            main.urlText = url.absoluteString
            main.analyze(userInitiated: true)
            MainWindow.show()
            return
        }
        vm.analyze()
    }

    private func configure(_ md: VideoMetadata) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ThumbnailView(url: md.thumbnail, width: 88)
                VStack(alignment: .leading, spacing: 4) {
                    PlatformBadge(platform: md.platform)
                    Text(md.title).font(.jukto(13, .medium)).lineLimit(2)
                    if let d = md.duration { Text(d.timecode).font(.jukto(11)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            OptionRows(parts: [.kind, .resolution, .container, .language, .subtitles, .cover, .limit], narrow: true)
                .environmentObject(vm)
            HStack {
                Button(L("Back")) { vm.reset() }.buttonStyle(PillButtonStyle())
                Spacer()
                Button {
                    downloads.enqueue(md, options: vm.options, directory: vm.saveDirectory)
                    vm.reset()
                } label: { Label([L("Download"), vm.downloadSize].compactMap { $0 }.joined(separator: "  "), systemImage: "arrow.down.to.line") }
                .buttonStyle(PillButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(vm.options.kind == .extras && !vm.options.hasExtras)
            }
        }
    }
}

private struct MiniRow: View {
    @ObservedObject var item: DownloadItem
    @EnvironmentObject var downloads: DownloadViewModel
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.metadata.title).font(.jukto(11)).lineLimit(1)
                    Spacer()
                    Text(item.status == .queued ? L("Queued") : String(format: "%.0f%%", item.progress * 100))
                        .font(.juktoMono(11)).foregroundStyle(.secondary)
                }
                GlassProgressBar(value: item.progress, height: 4)
            }
            // Cancel this download right from the menu bar.
            Button { downloads.cancel(item) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(L("Cancel this download"))
        }
    }
}
