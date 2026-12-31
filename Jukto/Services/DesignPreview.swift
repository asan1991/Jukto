import AppKit

/// Photographs of the window for the README, and for checking the design in CI: `Jukto -JuktoDesignPreview <scene>`
/// shows a sample video and sample downloads, with no network. The sample pictures are read from the folder in
/// JUKTO_PREVIEW (docs/preview in the repository); they are not part of the app.
@MainActor
enum DesignPreview {
    /// main, trim, quality, more, audio, extras, history, reading, error, empty, tall, settings,
    /// switch (the language changes while the window is open)
    static let scene: String? = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-JuktoDesignPreview") else { return nil }
        return i + 1 < a.count ? a[i + 1] : "main"
    }()

    private static func picture(_ name: String) -> URL? {
        ProcessInfo.processInfo.environment["JUKTO_PREVIEW"].map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
    }

    /// Gives the window the size in JUKTO_SIZE ("1000x720"), and writes down what a click on the header would reach.
    private static var arranged = false
    static func arrange(_ w: NSWindow) {
        guard scene != nil, !arranged else { return }
        arranged = true
        let size = (ProcessInfo.processInfo.environment["JUKTO_SIZE"] ?? "1000x720").split(separator: "x").compactMap { Double($0) }
        guard size.count == 2 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            w.setFrame(NSRect(x: 60, y: 60, width: size[0], height: size[1]), display: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let top = w.frame.height - JuktoBar.header * JuktoZoom.scale / 2
                for x in [27, 200, size[0] / 2, size[0] - 38] {
                    let hit = w.contentView?.superview?.hitTest(NSPoint(x: x, y: top))
                    print("click at \(Int(x)): \(hit.map { String(describing: type(of: $0)) } ?? "nothing")")
                }
                print("window \(Int(w.frame.width)) x \(Int(w.frame.height)), close button at \(w.standardWindowButton(.closeButton)?.frame ?? .zero)")
                fflush(stdout)
            }
        }
    }

    static func fill(_ state: AppState) {
        guard let scene, let page = URL(string: "https://www.youtube.com/watch?v=sample") else { return }
        let main = state.main
        if scene != "empty" { downloads(state, page); main.lastURL = page }
        switch scene {
        case "empty": return
        case "reading": main.urlText = page.absoluteString; main.isAnalyzing = true; return
        case "error":
            main.urlText = page.absoluteString
            main.errorMessage = "This video is not available in your country."
            return
        default: break
        }
        func stream(_ codec: MediaStream.Codec, _ fps: Int, _ mb: Double) -> MediaStream {
            MediaStream(codec: codec, fps: fps, bytes: mb * 1e6, exact: true)
        }
        var md = VideoMetadata(title: "Issyk-Kul at dawn, 8K drone film", uploader: "Sample channel", duration: 754,
                               thumbnail: picture(scene == "tall" ? "tall.jpg" : "lake.jpg"), platform: .youtube, originalURL: page,
                               downloadURL: page, maxHeight: 4320,
                               subtitleTracks: [SubtitleTrack(code: "en", name: "English", isAuto: false),
                                                SubtitleTrack(code: "ky", name: "Kyrgyz", isAuto: false)],
                               audioLanguages: ["en", "ru"])
        md.offer.choices = [(4320, stream(.av1, 60, 3100)), (2160, stream(.vp9, 60, 1400)), (1440, stream(.vp9, 60, 620)),
                            (1080, stream(.h264, 60, 236)), (720, stream(.h264, 60, 109)), (480, stream(.h264, 30, 52)),
                            (360, stream(.h264, 30, 31))].map { QualityChoice(size: $0.0, short: $0.0, streams: [$0.1]) }
        md.offer.sounds = [MediaStream(codec: .aac, bytes: 12e6, exact: true, kbps: 130)]
        if let sheet = picture("frames.jpg") {
            md.offer.storyboard = Storyboard(sheets: [sheet], rows: 5, columns: 5, tileWidth: 160, tileHeight: 90, secondsPerTile: 754.0 / 25)
        }
        main.useSniffed(md)
        main.urlText = page.absoluteString
        if let hd = md.offer.choices.first(where: { $0.size == 1080 }) { main.pick(hd) }
        if scene == "audio" { main.kind = .audio }
        if scene == "switch" { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Localization.shared.choose(.kyrgyz) } }
        if scene == "extras" { main.kind = .extras }
        if ["main", "trim", "quality", "tall"].contains(scene) {
            main.toggleTrim()
            main.options.clipStart = 83; main.options.clipEnd = 245
        }
    }

    private static func downloads(_ state: AppState, _ page: URL) {
        func row(_ title: String, _ file: String, _ size: Resolution) -> DownloadItem {
            let md = VideoMetadata(title: title, uploader: nil, duration: 300, thumbnail: picture(file), platform: .youtube,
                                   originalURL: page, downloadURL: page, maxHeight: 2160)
            let item = DownloadItem(metadata: md, options: DownloadOptions(), directory: state.main.saveDirectory)
            state.downloads.showPreparing(item, note: "")
            return item
        }
        let saved = row("Morning wave, slow motion", "surf.jpg", .p1080)
        saved.status = .completed; saved.savedBytes = 86e6; saved.outputURL = URL(fileURLWithPath: "/tmp/Morning wave.mp4")
        let running = row("Night drive through the city", "city.jpg", .p2160)
        running.progress = 0.62; running.speed = speedText(18.4e6); running.eta = "0:07"
        if state.downloads.history.entries.isEmpty {
            for (i, (title, file)) in [("Morning wave, slow motion", "surf.jpg"), ("Issyk-Kul at dawn, 8K drone film", "lake.jpg"),
                                       ("Night drive through the city", "city.jpg")].enumerated().reversed() {
                state.downloads.history.add(HistoryEntry(id: UUID(), title: title, platform: .youtube, path: "/tmp/\(i).mp4",
                                                         date: Date(timeIntervalSinceNow: Double(-i) * 90_000),
                                                         thumbnail: picture(file)?.absoluteString, format: "mp4", sourceURL: page.absoluteString))
            }
        }
    }
}
