import SwiftUI

/// Under the picture: what to save, how good, which part, and Download.
struct OptionsBar: View {
    @EnvironmentObject var main: MainViewModel
    @EnvironmentObject var downloads: DownloadViewModel
    @State private var showQuality = false
    @State private var showMore = false

    var body: some View {
        // One line when there is room for it, then without words where a symbol says it, then two lines.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                kinds(JuktoBar.height)
                quality(JuktoBar.height, note: true)
                trim(JuktoBar.height, words: true)
                more(JuktoBar.height)
                Spacer(minLength: 10)
                download(JuktoBar.height, size: true, wide: false)
            }
            HStack(spacing: 8) {
                kinds(JuktoBar.height)
                quality(JuktoBar.height, note: false)
                trim(JuktoBar.height, words: false)
                more(JuktoBar.height)
                Spacer(minLength: 8)
                download(JuktoBar.height, size: false, wide: false)
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    kinds(JuktoBar.smallHeight)
                    Spacer(minLength: 0)
                    trim(JuktoBar.smallHeight, words: false)
                    more(JuktoBar.smallHeight)
                }
                HStack(spacing: 8) {
                    quality(JuktoBar.smallHeight, note: false)
                    download(JuktoBar.smallHeight, size: true, wide: true)
                }
            }
        }
        .animation(JuktoAnimation.pill, value: main.options.kind)
        .onAppear {
            guard let scene = DesignPreview.scene else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showQuality = scene == "quality"; showMore = scene == "more" }
        }
    }

    private func kinds(_ height: CGFloat) -> some View {
        Segments(values: DownloadOptions.Kind.allCases, title: \.title, selection: $main.kind, height: height)
    }

    // MARK: how good
    private func quality(_ height: CGFloat, note: Bool) -> some View {
        Button { showQuality.toggle() } label: {
            HStack(spacing: 8) {
                Text(qualityTitle.0)
                if note, let n = qualityTitle.1 { Text(n).font(.jukto(14, .medium)).foregroundStyle(Color.juktoSub) }
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.juktoSub)
            }
        }
        .buttonStyle(BarButtonStyle(height: height))
        .fixedSize()
        .help(L("Choose the quality"))
        .popover(isPresented: $showQuality, arrowEdge: .top) {
            PopoverContent {
                QualityPanel { showQuality = false }.environmentObject(main)
            }
        }
    }

    /// "4K" "MP4" · "MP3" "best quality" · "Subtitles, cover"
    private var qualityTitle: (String, String?) {
        let o = main.options
        switch o.kind {
        case .video:
            let size = main.choice?.label ?? (o.resolution == .best ? L("Best quality") : o.resolution.label)
            return (size, o.format.label)
        case .audio:
            return o.isExtrasOnly ? (L("Original"), L("sound track")) : ("MP3", nil)
        case .extras:
            let parts = [o.subtitleMode != .off ? L("Subtitles") : nil, o.coverMode != .off ? L("Cover") : nil].compactMap { $0 }
            return (parts.isEmpty ? L("Nothing chosen") : parts.joined(separator: " + "), nil)
        }
    }

    // MARK: which part
    @ViewBuilder private func trim(_ height: CGFloat, words: Bool) -> some View {
        if main.canTrim {
            let on = main.isTrimming
            Button { withAnimation(JuktoAnimation.pill) { main.toggleTrim() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "scissors").font(.system(size: 15, weight: .medium))
                    if words {
                        Text(on ? (main.options.clipEnd - main.options.clipStart).timecode : L("Trim"))
                            .font(on ? .juktoMono(14, .medium) : .jukto(14, .semibold))
                    }
                }
            }
            .buttonStyle(BarButtonStyle(look: on ? .on : .quiet, square: !words, height: height))
            .fixedSize()
            .help(on ? L("Save the whole video") : L("Save only a part of the video"))
            .accessibilityLabel(L("Trim")).accessibilityAddTraits(on ? .isSelected : [])
        }
    }

    // MARK: the rest
    @ViewBuilder private func more(_ height: CGFloat) -> some View {
        if main.options.kind != .extras {
            Button { showMore.toggle() } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                    .frame(width: height, height: height)
                    .overlay(alignment: .topTrailing) {       // something in there differs from the usual
                        if hasMore { Circle().fill(Color.juktoBlue).frame(width: 8, height: 8).padding(9) }
                    }
            }
            .buttonStyle(BarButtonStyle(square: true, height: height))
            .help(L("Format, subtitles, language, cover, size limit"))
            .accessibilityLabel(L("More options"))
            .popover(isPresented: $showMore, arrowEdge: .top) {
                PopoverContent { MorePanel().environmentObject(main) }
            }
        }
    }

    private var hasMore: Bool {
        let o = main.options
        return o.coverMode != .off || o.audioTrack != nil || (o.targetSizeMB != nil && !o.isExtrasOnly)
            || (o.kind == .video && (o.subtitleMode != .off || o.format != .mp4))
    }

    private func download(_ height: CGFloat, size: Bool, wide: Bool) -> some View {
        Button { main.download(with: downloads) } label: {
            HStack(spacing: 10) {
                Image(systemName: main.justAdded ? "checkmark" : "arrow.down.to.line").font(.system(size: 16, weight: .bold))
                Text(main.justAdded ? L("Added") : L("Download"))
                if size, !main.justAdded, let s = main.downloadSize { Text(s).font(.juktoMono(14, .medium)).opacity(0.92) }
            }
            .frame(maxWidth: wide ? .infinity : nil)
        }
        .buttonStyle(BarButtonStyle(look: .main, height: height))
        .fixedSize(horizontal: !wide, vertical: false)
        .keyboardShortcut(.defaultAction)
        .disabled(main.options.kind == .extras && !main.options.hasExtras)
        .help(L("Save to {0}", main.saveDirectory.lastPathComponent))
    }
}

// MARK: - Quality
/// The list that opens from the quality button: the sizes the video really comes in, with what each one weighs.
struct QualityPanel: View {
    @EnvironmentObject var main: MainViewModel
    var close: () -> Void

    var body: some View {
        switch main.options.kind {
        case .video: list { videoRows }
        case .audio: list { soundRows }
        case .extras: OptionRows(parts: [.subtitles, .cover]).padding(18)
        }
    }

    private func list<C: View>(@ViewBuilder _ rows: () -> C) -> some View {
        VStack(spacing: 2) { rows() }.padding(8).frame(width: Localization.shared.language == .english ? 340 : 400)   // "converted for QuickTime" is longer
    }

    @ViewBuilder private var videoRows: some View {
        if main.offer.choices.isEmpty {
            // The page doesn't say which sizes it has.
            ForEach(Resolution.allCases.filter { r in r == .best || (main.metadata?.maxHeight).map { r.rawValue <= $0 } ?? (r.rawValue <= 1080) }) { r in
                row(r == .best ? L("Best") : r.label, r == .best ? L("the largest there is") : L("at most"), nil, on: main.options.resolution == r) { main.pick(r) }
            }
        } else {
            ForEach(main.offer.choices) { c in
                row(c.label, note(c), main.size(of: c)?.text, on: c == main.choice) { main.pick(c) }
            }
        }
    }

    @ViewBuilder private var soundRows: some View {
        row("MP3", L("plays anywhere"), main.soundSize(original: false)?.text, on: !main.options.isExtrasOnly) { main.pickSound(original: false) }
        row(L("Original"), L("as the site has it"), main.soundSize(original: true)?.text, on: main.options.isExtrasOnly) { main.pickSound(original: true) }
    }

    /// "H.264, 60 fps", or that this Mac needs the file converted first.
    private func note(_ c: QualityChoice) -> String {
        guard let e = main.estimate(c) else { return main.options.format.label }
        let fps = e.fps > 30 ? ", " + L("{0} fps", e.fps) : ""
        if main.converts(c, e) { return L("converted for QuickTime") }
        return (e.codec == .other ? main.options.format.label : e.codec.rawValue) + fps
    }

    private func row(_ title: String, _ note: String, _ size: String?, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { action(); close() } label: { EmptyView() }
            .buttonStyle(QualityRowStyle(title: title, note: note, size: size, on: on))
            .accessibilityLabel([title, note, size].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct QualityRowStyle: ButtonStyle {
    let title: String, note: String
    let size: String?
    let on: Bool
    func makeBody(configuration: Configuration) -> some View { Row(style: self, pressed: configuration.isPressed) }

    private struct Row: View {
        let style: QualityRowStyle
        let pressed: Bool
        @State private var hovering = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
            HStack(spacing: 10) {
                Text(style.title).font(.jukto(14, .semibold)).fixedSize().frame(minWidth: 66, alignment: .leading)
                Text(style.note).font(.jukto(13, .medium)).opacity(style.on ? 0.92 : 1)
                    .foregroundStyle(style.on ? Color.white : Color.juktoSub).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let size = style.size { Text(size).font(.juktoMono(13)) }
            }
            .foregroundStyle(style.on ? Color.white : Color.juktoInk)
            .padding(.horizontal, 12).frame(height: 40)
            .background(shape.fill(style.on ? Color.juktoBlue : hovering ? Color.juktoRaise : .clear))
            .contentShape(shape)
            .pressDip(pressed)
            .onHover { hovering = $0 }
        }
    }
}

/// What opens from the "…" button.
private struct MorePanel: View {
    @EnvironmentObject var main: MainViewModel
    var body: some View {
        OptionRows(parts: main.options.kind == .audio
                   ? (main.options.isExtrasOnly ? [.language, .cover] : [.language, .cover, .limit])
                   : [.container, .subtitles, .language, .cover, .limit])
            .padding(18)
    }
}
