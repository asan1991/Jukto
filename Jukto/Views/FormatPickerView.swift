import SwiftUI

/// A small option that opens a menu (language lists).
struct MenuPill<Content: View>: View {
    let title: String
    var isSelected: Bool
    let content: Content

    init(title: String, isSelected: Bool, @ViewBuilder content: () -> Content) {
        self.title = title; self.isSelected = isSelected; self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Menu { content } label: {
            HStack(spacing: 5) {
                Text(title).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.jukto(12, .semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.juktoInk)
            .background(GlassBody(shape: shape, prominent: isSelected))
            .glassRim(shape)
        }
        .menuStyle(.button).buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// The options as labelled rows of small buttons, for the panels and the menu bar window. Rows that make no sense
/// for the video (one language, no subtitles) are left out.
struct OptionRows: View {
    enum Part { case kind, container, resolution, subtitles, language, cover, limit }

    @EnvironmentObject var main: MainViewModel
    var parts: [Part]
    var narrow = false

    private var o: DownloadOptions { main.options }
    private var extras: Bool { o.kind == .extras }
    private var tracks: [SubtitleTrack] { main.metadata?.subtitleTracks ?? [] }
    private var languages: [String] { main.metadata?.audioLanguages ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: narrow ? 8 : 12) {
            ForEach(parts, id: \.self) { part in row(part) }
        }
        .animation(JuktoAnimation.pill, value: main.options)
        .onChange(of: main.options.format) { _, new in
            if new == .mov, main.options.subtitleMode == .embed { main.options.subtitleMode = .srt }   // .mov can't hold embedded subs reliably
            if new == .webm, main.options.coverMode == .embed { main.options.coverMode = .file }       // .webm can't hold cover art
        }
    }

    @ViewBuilder private func row(_ part: Part) -> some View {
        switch part {
        case .kind:
            line("Save") {
                ForEach(DownloadOptions.Kind.allCases) { k in
                    ChoicePill(title: k.rawValue, isSelected: o.kind == k) { main.kind = k }
                }
            }
        case .container:
            if o.kind == .video {
                line("Format") {
                    ForEach(OutputFormat.allCases.filter { !$0.isAudio }) { f in
                        ChoicePill(title: f.label, isSelected: o.format == f) { main.options.format = f }
                    }
                }
            }
        case .resolution:
            if o.kind == .video, !main.offer.choices.isEmpty {
                line("Quality") {
                    ForEach(main.offer.choices) { c in
                        ChoicePill(title: c.label, isSelected: c == main.choice) { main.pick(c) }
                    }
                }
            }
        case .subtitles:
            if o.kind != .audio { subtitles }
        case .language:
            if languages.count > 1, !extras { language }
        case .cover:
            line("Cover") {
                ChoicePill(title: "Off", isSelected: o.coverMode == .off) { main.options.coverMode = .off }
                ChoicePill(title: "JPG file", isSelected: o.coverMode == .file) { main.options.coverMode = .file }
                if o.format != .webm, !o.isExtrasOnly {
                    ChoicePill(title: "Inside the file", isSelected: o.coverMode == .embed) { main.options.coverMode = .embed }
                }
            }
        case .limit:
            if !o.isExtrasOnly { limit }
        }
    }

    // MARK: rows
    @ViewBuilder private var subtitles: some View {
        if tracks.isEmpty {
            if extras { line("Subtitles") { Text("This video has none").font(.jukto(12, .medium)).foregroundStyle(Color.juktoSub).padding(.vertical, 6) } }
        } else {
            line("Subtitles") {
                ChoicePill(title: "Off", isSelected: o.subtitleMode == .off) { main.options.subtitleMode = .off }
                if o.format != .mov, !extras { ChoicePill(title: "Inside the video", isSelected: o.subtitleMode == .embed) { set(.embed) } }
                ChoicePill(title: "SRT file", isSelected: o.subtitleMode == .srt) { set(.srt) }
                ChoicePill(title: "VTT file", isSelected: o.subtitleMode == .vtt) { set(.vtt) }
            }
            if o.subtitleMode != .off {
                line("") {
                    MenuPill(title: chosenTrack ?? "Choose the language", isSelected: false) {
                        ForEach(tracks) { t in
                            Button(t.name) { main.options.subtitleCode = t.code; main.options.subtitleIsAuto = t.isAuto }
                        }
                    }
                }
            }
        }
    }
    private func set(_ mode: SubtitleMode) {
        var new = main.options
        new.subtitleMode = mode
        if new.subtitleCode == nil, let t = main.metadata?.preferredSubtitles { new.subtitleCode = t.code; new.subtitleIsAuto = t.isAuto }
        main.options = new
    }
    private var chosenTrack: String? { tracks.first { $0.code == o.subtitleCode && $0.isAuto == o.subtitleIsAuto }?.name }

    private var language: some View {
        line("Language") {
            ChoicePill(title: "Default", isSelected: o.audioTrack == nil) { main.options.audioTrack = nil }
            MenuPill(title: o.audioTrack.flatMap { $0 == "*" ? nil : name($0) } ?? "Choose", isSelected: o.audioTrack != nil && o.audioTrack != "*") {
                ForEach(languages, id: \.self) { code in Button(name(code)) { main.options.audioTrack = code } }
            }
            if o.kind == .video { ChoicePill(title: "All of them", isSelected: o.audioTrack == "*") { main.options.audioTrack = "*" } }
        }
    }
    private func name(_ code: String) -> String { Locale.current.localizedString(forIdentifier: code) ?? code }

    private var limit: some View {
        line("Size limit") {
            ChoicePill(title: "None", isSelected: o.targetSizeMB == nil) { main.options.targetSizeMB = nil }
            ChoicePill(title: "Fit into…", isSelected: o.targetSizeMB != nil) { if o.targetSizeMB == nil { main.options.targetSizeMB = 25 } }
            if o.targetSizeMB != nil {
                HStack(spacing: 4) {
                    TextField("MB", value: Binding(get: { main.options.targetSizeMB ?? 25 }, set: { main.options.targetSizeMB = max(1, $0) }), format: .number)
                        .textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 46)
                    Text("MB").foregroundStyle(Color.juktoSub)
                }
                .font(.juktoMono(12, .medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(GlassBody(shape: RoundedRectangle(cornerRadius: 9, style: .continuous)))
            }
        }
    }

    @ViewBuilder private func line<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        if narrow {
            VStack(alignment: .leading, spacing: 4) {
                if !title.isEmpty { Text(title).font(.jukto(11, .medium)).foregroundStyle(Color.juktoSub) }
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { content() }.padding(1) }
            }
        } else {
            HStack(spacing: 6) {
                Text(title).font(.jukto(13, .medium)).foregroundStyle(Color.juktoSub).frame(width: 84, alignment: .leading)
                content()
            }
        }
    }
}
