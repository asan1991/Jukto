import SwiftUI

/// A pill that opens a menu (language lists etc.).
struct MenuPill<Content: View>: View {
    let title: String
    var isSelected: Bool
    let content: Content
    @Environment(\.colorScheme) private var scheme

    init(title: String, isSelected: Bool, @ViewBuilder content: () -> Content) {
        self.title = title; self.isSelected = isSelected; self.content = content()
    }

    var body: some View {
        Menu { content } label: {
            HStack(spacing: 5) {
                Text(title).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 5)
            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.85))
            .background(Capsule(style: .continuous)
                .fill(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(JuktoGlass.quiet(scheme))))
            .shadow(color: isSelected ? JuktoGlass.accentGlow : .clear, radius: 5, y: 2)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct FormatPickerView: View {
    @Binding var options: DownloadOptions
    private var extras: Bool { options.isExtrasOnly }
    var duration: Double? = nil
    var maxHeight: Int? = nil
    var subtitleTracks: [SubtitleTrack] = []
    var audioLanguages: [String] = []
    var showClip = true
    var compact = false

    var body: some View {
        GlassCard(padding: compact ? 10 : 16) {
            VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                row("Format") {
                    ForEach(OutputFormat.allCases) { f in
                        // Pressing the chosen format again un-chooses it: then only sound, subtitles or cover are saved.
                        ChoicePill(title: f.label, isSelected: !extras && options.format == f) {
                            if !extras && options.format == f { options.extrasOnly = true }
                            else { options.format = f; options.extrasOnly = nil }
                        }
                    }
                }
                if extras {
                    Text("No video: choose what to save on its own — the sound track, subtitles or the cover. Press a format to download the video again.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, compact ? 0 : 108)
                    row("Sound") {
                        ChoicePill(title: "Off", isSelected: !(options.extraAudio ?? false)) { options.extraAudio = nil }
                        ChoicePill(title: "Original track", symbol: "waveform", isSelected: options.extraAudio ?? false) { options.extraAudio = true }
                        if options.extraAudio ?? false, audioLanguages.count > 1 {
                            MenuPill(title: audioTitle, isSelected: options.audioTrack != nil) {
                                Button("Default") { options.audioTrack = nil }
                                ForEach(audioLanguages, id: \.self) { code in
                                    Button(languageName(code)) { options.audioTrack = code }
                                }
                            }
                        }
                    }
                    if !subtitleTracks.isEmpty { row("Subtitles") { subtitleControls } }
                    row("Cover art") { coverControls }
                } else {
                if !options.format.isAudio {
                    row("Resolution") {
                        ForEach(Resolution.allCases) { r in
                            ChoicePill(title: r.label, isSelected: options.resolution == r,
                                       isDimmed: r != .best && (maxHeight.map { r.rawValue > $0 } ?? false)) { options.resolution = r }
                        }
                    }
                }
                if showClip, let d = duration, d > 0 {
                    row("Trim") {
                        ChoicePill(title: "Trim", symbol: "scissors", isSelected: options.clipEnabled) {
                            options.clipEnabled.toggle()
                            if options.clipEnabled, options.clipEnd <= options.clipStart { options.clipEnd = d }
                        }
                    }
                }
                if audioLanguages.count > 1 { row("Audio") { audioControls } }
                if !options.format.isAudio, !subtitleTracks.isEmpty { row("Subtitles") { subtitleControls } }
                row("Cover art") { coverControls }
                row("Target size") { sizeControls }
                }
            }
        }
        .animation(JuktoAnimation.pill, value: options)
        .onChange(of: options.extrasOnly) { _, on in
            guard on ?? false else { return }
            if options.subtitleMode == .embed { options.subtitleMode = .srt }
            if options.coverMode == .embed { options.coverMode = .file }
            options.clipEnabled = false
        }
        .onChange(of: options.format) { _, new in
            if new == .mov, options.subtitleMode == .embed { options.subtitleMode = .srt }   // .mov can't hold embedded subs reliably
            if new == .webm, options.coverMode == .embed { options.coverMode = .file }       // .webm can't hold cover art
        }
    }

    // MARK: audio
    @ViewBuilder private var audioControls: some View {
        ChoicePill(title: "Default", isSelected: options.audioTrack == nil) { options.audioTrack = nil }
        MenuPill(title: audioTitle, isSelected: options.audioTrack != nil && options.audioTrack != "*") {
            ForEach(audioLanguages, id: \.self) { code in
                Button(languageName(code)) { options.audioTrack = code }
            }
        }
        if !options.format.isAudio {
            ChoicePill(title: "All tracks", isSelected: options.audioTrack == "*") { options.audioTrack = "*" }
        }
    }
    private var audioTitle: String {
        if let a = options.audioTrack, a != "*" { return languageName(a) }
        return "Language"
    }

    // MARK: subtitles
    @ViewBuilder private var subtitleControls: some View {
        ChoicePill(title: "Off", isSelected: options.subtitleMode == .off) { options.subtitleMode = .off }
        if options.format != .mov, !extras {
            ChoicePill(title: "Embed", isSelected: options.subtitleMode == .embed) { setSubtitles(.embed) }
        }
        ChoicePill(title: ".srt file", isSelected: options.subtitleMode == .srt) { setSubtitles(.srt) }
        ChoicePill(title: ".vtt file", isSelected: options.subtitleMode == .vtt) { setSubtitles(.vtt) }
        if options.subtitleMode != .off {
            MenuPill(title: subtitleTitle, isSelected: true) {
                ForEach(subtitleTracks) { t in
                    Button(t.name) { options.subtitleCode = t.code; options.subtitleIsAuto = t.isAuto }
                }
            }
        }
    }
    private func setSubtitles(_ mode: SubtitleMode) {
        options.subtitleMode = mode
        if options.subtitleCode == nil, let t = defaultTrack {
            options.subtitleCode = t.code; options.subtitleIsAuto = t.isAuto
        }
    }
    private var defaultTrack: SubtitleTrack? {
        let sys = Locale.current.language.languageCode?.identifier
        return subtitleTracks.first { !$0.isAuto && $0.code.hasPrefix(sys ?? "\u{0}") }
            ?? subtitleTracks.first { !$0.isAuto } ?? subtitleTracks.first
    }
    private var subtitleTitle: String {
        subtitleTracks.first { $0.code == options.subtitleCode && $0.isAuto == options.subtitleIsAuto }?.name ?? "Choose language"
    }
    private func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    // MARK: cover art
    @ViewBuilder private var coverControls: some View {
        ChoicePill(title: "Off", isSelected: options.coverMode == .off) { options.coverMode = .off }
        ChoicePill(title: "File (.jpg)", isSelected: options.coverMode == .file) { options.coverMode = .file }
        if options.format != .webm, !extras {
            ChoicePill(title: "Embed", isSelected: options.coverMode == .embed) { options.coverMode = .embed }
        }
    }

    // MARK: size
    @ViewBuilder private var sizeControls: some View {
        ChoicePill(title: "Original", isSelected: options.targetSizeMB == nil) { options.targetSizeMB = nil }
        ChoicePill(title: "Custom", isSelected: options.targetSizeMB != nil) {
            if options.targetSizeMB == nil { options.targetSizeMB = 25 }
        }
        if options.targetSizeMB != nil {
            HStack(spacing: 4) {
                TextField("MB", value: Binding(get: { options.targetSizeMB ?? 25 },
                                               set: { options.targetSizeMB = max(1, $0) }),
                          format: .number)
                    .textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 44)
                Text("MB").foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .padding(.horizontal, 14).padding(.vertical, 5)
            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
        }
    }

    @ViewBuilder
    private func row<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        let pills = ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) { content() }.padding(.vertical, 5).padding(.horizontal, 2)
        }
        if compact {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                pills
            }
        } else {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                pills
            }
        }
    }
}
