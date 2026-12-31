import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class MainViewModel: ObservableObject {
    @Published var urlText = ""
    @Published var metadata: VideoMetadata?
    @Published var isAnalyzing = false
    @Published var errorMessage: String?
    @Published var options = DownloadOptions()
    @Published var isDropTargeted = false
    @Published var captureRequest: CaptureRequest?
    var lastURL: URL?
    /// Covers known from the address alone (YouTube): the picture is there while the page is still being read.
    @Published private(set) var earlyPictures: [URL] = []
    /// This video is already in the downloads list: a newly copied link may take its place.
    @Published private(set) var handedOver = false
    /// For a moment after Download was pressed.
    @Published private(set) var justAdded = false
    /// The size asked for last: the best there is (nil), or at most this. Kept from video to video, also when one
    /// of them doesn't come that large.
    private var wish: Int?
    /// The container to come back to from Audio, and the subtitle and cover choices to come back to from Extras.
    private var videoFormat: OutputFormat = .mp4
    private var beforeExtras: DownloadOptions?
    @Published var saveDirectory: URL {
        didSet { UserDefaults.standard.set(saveDirectory.path, forKey: JuktoConstants.Keys.saveDirectory) }
    }

    private var analyzeTask: Task<Void, Never>?
    /// The last page the browser opened by itself after yt-dlp couldn't read it (never twice in a row for one page).
    private var autoCapturedURL: URL?
    private var defaults: UserDefaults { .standard }

    init() {
        let d = UserDefaults.standard
        if let p = d.string(forKey: JuktoConstants.Keys.saveDirectory) {
            saveDirectory = URL(fileURLWithPath: p, isDirectory: true)
        } else {
            saveDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory())
        }
        if let f = d.string(forKey: JuktoConstants.Keys.defaultFormat).flatMap(OutputFormat.init(rawValue:)) {
            options.format = f
            if !f.isAudio { videoFormat = f }
        }
        let r = d.integer(forKey: JuktoConstants.Keys.defaultResolution)
        wish = Resolution(rawValue: r) == nil || r == 0 ? nil : r
        applyWish()
    }

    // MARK: what to save
    /// Video, Audio or Extras. Going to Extras and back brings the earlier subtitle and cover choices back.
    var kind: DownloadOptions.Kind {
        get { options.kind }
        set {
            guard newValue != options.kind else { return }
            var o = options
            if let b = beforeExtras {
                o.subtitleMode = b.subtitleMode; o.subtitleCode = b.subtitleCode; o.subtitleIsAuto = b.subtitleIsAuto
                o.coverMode = b.coverMode
                beforeExtras = nil
            }
            if !o.format.isAudio { videoFormat = o.format }
            o.extrasOnly = nil; o.extraAudio = nil
            o.format = newValue == .audio ? .mp3 : videoFormat
            if newValue == .extras {
                beforeExtras = o
                o.extrasOnly = true
                o.coverMode = .file
                if let md = metadata, !md.subtitleTracks.isEmpty {
                    if o.subtitleMode != .vtt { o.subtitleMode = .srt }
                    if o.subtitleCode == nil, let t = md.preferredSubtitles { o.subtitleCode = t.code; o.subtitleIsAuto = t.isAuto }
                }
            }
            options = o
        }
    }

    /// Audio: an MP3, or the sound track exactly as the site has it.
    func pickSound(original: Bool) {
        options.format = .mp3
        options.extrasOnly = original ? true : nil
        options.extraAudio = original ? true : nil
    }

    var offer: MediaOffer { metadata?.offer ?? MediaOffer() }
    /// The chosen line of the quality list.
    var choice: QualityChoice? {
        if options.resolution == .best { return offer.choices.first }
        return offer.choices.first { $0.short == options.exactShort } ?? offer.choice(for: options.resolution.rawValue)
    }
    func pick(_ c: QualityChoice) {
        wish = c == offer.choices.first ? nil : c.size
        applyWish()
    }
    /// For pages that don't say which sizes they have.
    func pick(_ r: Resolution) {
        wish = r == .best ? nil : r.rawValue
        applyWish()
    }
    private func applyWish() {
        if let c = offer.choice(for: wish) {
            if c == offer.choices.first { options.resolution = .best; return }
            options.resolution = Resolution.allCases.first { $0 != .best && $0.rawValue <= c.size } ?? .p360
            options.exactShort = c.short
        } else {
            options.resolution = wish.flatMap(Resolution.init(rawValue:)) ?? .best
        }
    }

    // MARK: trimming
    var canTrim: Bool { (metadata?.duration ?? 0) > 0 && !options.isExtrasOnly }
    var isTrimming: Bool { canTrim && options.clipEnabled }
    func toggleTrim() {
        options.clipEnabled.toggle()
        if options.clipEnabled, options.clipEnd <= options.clipStart { options.clipStart = 0; options.clipEnd = metadata?.duration ?? 0 }
    }
    /// The part of the video that will be saved, 0…1.
    private var share: Double {
        guard isTrimming, let r = options.clipRange, let d = metadata?.duration, d > 0 else { return 1 }
        return min(1, (r.upperBound - r.lowerBound) / d)
    }

    // MARK: how large it will be
    struct Size { var bytes: Double; var exact: Bool; var text: String { (exact ? "" : "~") + sizeText(bytes) } }

    /// What a line of the quality list will be saved as; nil when the page doesn't say.
    func estimate(_ c: QualityChoice) -> MediaOffer.Estimate? {
        offer.estimate(c, container: options.format, best: c == offer.choices.first, playsAV1: MediaSupport.playsAV1)
    }
    /// QuickTime doesn't play this codec, so Jukto converts the file after the download (not above 4K: that would
    /// take hours, the original is kept).
    func converts(_ c: QualityChoice, _ e: MediaOffer.Estimate) -> Bool {
        guard options.format == .mp4 || options.format == .mov, c.short <= 2160 else { return false }
        return !(e.codec == .h264 || e.codec == .hevc || (e.codec == .av1 && MediaSupport.playsAV1))
    }
    func size(of c: QualityChoice) -> Size? {
        guard let e = estimate(c), let b = e.bytes else { return nil }
        return Size(bytes: b * share, exact: e.exact && share == 1 && !converts(c, e))
    }
    func soundSize(original: Bool) -> Size? {
        if original { return offer.soundBytes().map { Size(bytes: $0, exact: true) } }
        guard !offer.sounds.isEmpty || !offer.choices.isEmpty, let d = metadata?.duration else { return nil }
        return Size(bytes: 245 * 125 * d * share, exact: false)            // MP3 at its best variable quality
    }
    /// The figure on the Download button.
    var downloadSize: String? {
        if let mb = options.targetSizeMB, !options.isExtrasOnly { return "\(mb) " + L("MB") }
        switch options.kind {
        case .video: return choice.flatMap(size(of:))?.text
        case .audio: return soundSize(original: options.isExtrasOnly)?.text
        case .extras: return nil
        }
    }

    /// Hands the video to the downloads list. It stays on the stage, so another size or another part can follow.
    func download(with downloads: DownloadViewModel) {
        guard let md = metadata else { return }
        downloads.enqueue(md, options: options, directory: saveDirectory)
        handedOver = true
        justAdded = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            self?.justAdded = false
        }
    }

    var autoAnalyze: Bool { defaults.bool(forKey: JuktoConstants.Keys.autoAnalyze) }

    func paste(analyze: Bool? = nil) {
        guard let s = NSPasteboard.general.string(forType: .string) else { return }
        urlText = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if analyze ?? autoAnalyze { self.analyze(userInitiated: true) }      // pressing Paste is the person's own action
    }

    func receiveClipboard(_ url: URL) {
        // Never in the middle of something: only onto an empty stage, a failed link or a video that is already downloading.
        guard !isAnalyzing, handedOver || errorMessage != nil || (urlText.isEmpty && metadata == nil),
              url != lastURL || (urlText.isEmpty && metadata == nil) else { return }
        urlText = url.absoluteString
        if autoAnalyze { analyze() }
    }

    /// `userInitiated`: the person pressed Analyze (or Return / dropped a link). If the link has no particular video
    /// in it, the page opens straight away so they can pick one; automatic analysis (paste, clipboard) only says so.
    /// `fallback`: a stream the page browser saw this page play, used if yt-dlp can't read the page.
    func analyze(userInitiated: Bool = false, fallback: VideoMetadata? = nil) {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URLDetector.firstURL(in: trimmed) else {
            errorMessage = L("That doesn't look like a link."); return
        }
        lastURL = url
        handedOver = false
        if !URLDetector.pointsToVideo(url) {
            analyzeTask?.cancel()
            isAnalyzing = false; metadata = nil; earlyPictures = []
            if userInitiated {
                errorMessage = nil
                captureRequest = CaptureRequest(url: url, choosing: true)
            } else {
                errorMessage = L("This link has no specific video. Press Analyze to open the page and choose one.")
            }
            return
        }
        analyzeTask?.cancel()
        isAnalyzing = true; errorMessage = nil; metadata = nil
        earlyPictures = URLDetector.earlyPictures(url)
        analyzeTask = Task { [weak self] in
            do {
                let md = try await YTDLPService.shared.fetchMetadata(for: url)
                guard let self, !Task.isCancelled else { return }
                self.show(md)
            } catch {
                // Superseded by a newer link (or cleared): that one now says what the window shows.
                if Task.isCancelled { return }
                if error is CancellationError {
                    // stopped from elsewhere: nothing to say
                } else if case JuktoError.authRequired(let p, _) = error {
                    self?.errorMessage = L("Sign in to {0} to continue.", p.displayName)
                    AppState.shared.auth.requestLogin(p)
                    MainWindow.show()
                } else if let fb = fallback, let self {
                    self.useSniffed(fb)            // the page played it, so download that stream directly
                    JuktoLog.record("analyze", "\(Platform.detect(url).displayName): used the page's stream after: \(error.localizedDescription)")
                } else if let self, userInitiated, Platform.detect(url) == .unknown, self.autoCapturedURL != url {
                    // A site yt-dlp can't read: open the page right away so the person can play / choose the video there.
                    self.autoCapturedURL = url
                    self.errorMessage = nil
                    self.captureRequest = CaptureRequest(url: url, choosing: false)
                    JuktoLog.record("analyze", "\(Platform.detect(url).displayName): opened the page after: \(error.localizedDescription)")
                } else {
                    self?.errorMessage = error.localizedDescription
                    JuktoLog.record("analyze", "\(Platform.detect(url).displayName): \(error.localizedDescription)")
                }
            }
            self?.isAnalyzing = false
        }
    }

    /// True when analysis failed and the capture browser may still find the video on the page.
    var canCapture: Bool {
        guard let u = lastURL, errorMessage != nil, metadata == nil, !isAnalyzing else { return false }
        return Platform.detect(u) == .unknown
    }

    func useSniffed(_ md: VideoMetadata) {
        errorMessage = nil
        handedOver = false
        show(md)
    }

    /// A new video on the stage: the size asked for last, no trim, no subtitles, everything else as it was.
    private func show(_ md: VideoMetadata) {
        if options.kind == .extras { kind = .video }
        metadata = md
        clearPerVideo()
        options.clipEnd = md.duration ?? 0
        applyWish()
    }

    private func clearPerVideo() {
        options.clipEnabled = false; options.clipStart = 0; options.clipEnd = 0
        options.subtitleMode = .off; options.subtitleCode = nil; options.audioTrack = nil
        beforeExtras = nil
    }

    func reset() {
        analyzeTask?.cancel()
        urlText = ""; metadata = nil; errorMessage = nil; isAnalyzing = false
        earlyPictures = []; handedOver = false
        clearPerVideo()
    }

    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first else { return false }
        if p.canLoadObject(ofClass: URL.self) {
            _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                Task { @MainActor in self?.urlText = url.absoluteString; self?.analyze(userInitiated: true) }
            }
            return true
        }
        if p.canLoadObject(ofClass: NSString.self) {
            _ = p.loadObject(ofClass: NSString.self) { [weak self] s, _ in
                guard let s = s as? String else { return }
                Task { @MainActor in self?.urlText = s; self?.analyze(userInitiated: true) }
            }
            return true
        }
        return false
    }

    func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        panel.directoryURL = saveDirectory; panel.prompt = L("Choose")
        if panel.runModal() == .OK, let url = panel.url { saveDirectory = url }
    }
}
