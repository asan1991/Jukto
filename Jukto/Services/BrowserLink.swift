import AppKit
import UserNotifications

/// Links from the Jukto browser extension (browser-extension/ in the repository).
///
///     jukto://download?url=<page>&mode=best|mp3&media=<stream>&title=<title>
///     jukto://open?url=<page>&media=<stream>&title=<title>
///
/// `url`   — the page (or the embedded player's frame) that plays the video; yt-dlp reads it first.
/// `media` — optional: a direct stream the extension saw the page play (mp4 / m3u8 / mpd / mp3 …),
///           used when yt-dlp can't read the page (the same fallback the in-app page browser uses).
/// `mode`  — best: the highest resolution in the default video format; mp3: sound only; open: show Jukto
///           with the link analysed, so every option (resolution, trim, subtitles…) can be chosen.
///
/// Only http(s) addresses are accepted. Chrome asks the person before it opens a jukto:// link for a site,
/// so a page can't start a download silently; the worst a link can do is save one file into the save folder.
@MainActor
enum BrowserLink {
    static let scheme = "jukto"

    /// Registers for URL events before SwiftUI does, so a link never opens a second window.
    static func install() {
        NSAppleEventManager.shared().setEventHandler(
            Handler.shared, andSelector: #selector(Handler.handle(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    final class Handler: NSObject {
        static let shared = Handler()
        @objc func handle(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
            guard let s = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
                  let url = URL(string: s) else { return }
            MainActor.assumeIsolated { BrowserLink.open(url) }
        }
    }

    struct Request: Equatable {
        enum Mode: String { case best, mp3, open }
        var mode: Mode
        var page: URL
        var media: URL?
        var title: String?
    }

    /// Reads a jukto:// link; nil when it isn't one of ours or carries no usable address.
    nonisolated static func parse(_ url: URL) -> Request? {
        guard url.scheme?.lowercased() == scheme,
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = c.queryItems ?? []
        func value(_ n: String) -> String? { items.first { $0.name == n }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        func web(_ n: String) -> URL? {
            guard let s = value(n), let u = URL(string: s), let sc = u.scheme?.lowercased(),
                  sc == "http" || sc == "https", u.host != nil else { return nil }
            return u
        }
        let action = (c.host ?? c.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let mode: Request.Mode
        switch action {
        case "open": mode = .open
        case "download": mode = Request.Mode(rawValue: value("mode")?.lowercased() ?? "best") ?? .best
        default: return nil
        }
        let media = web("media")
        guard let page = web("url") ?? media else { return nil }
        let title = value("title").map { String($0.prefix(200)) }
        return Request(mode: mode, page: page, media: media, title: title)
    }

    static func open(_ url: URL) {
        guard let req = parse(url) else { return }
        handle(req)
    }

    /// A request from the extension, by a jukto:// link or through the local bridge (BrowserBridge).
    static func handle(_ req: Request) {
        let state = AppState.shared
        state.monitor.markHandled()                       // the same link on the clipboard isn't analysed twice
        switch req.mode {
        case .open:
            state.main.urlText = req.page.absoluteString
            state.main.analyze(userInitiated: true, fallback: req.media.map { stream(req, $0) })
            MainWindow.show()
        case .best, .mp3:
            download(req, state: state)
        }
    }

    /// The stream the page played, as a download job (page as Referer, like the in-app page browser does).
    private static func stream(_ req: Request, _ media: URL) -> VideoMetadata {
        var md = VideoMetadata(title: req.title ?? req.page.host ?? "video", uploader: req.page.host, duration: nil,
                               thumbnail: nil, platform: .unknown, originalURL: req.page, downloadURL: media, maxHeight: nil)
        md.referer = req.page; md.sniffed = true
        return md
    }

    private static func options(for mode: Request.Mode) -> DownloadOptions {
        var o = DownloadOptions()
        if mode == .mp3 {
            o.format = .mp3
        } else {
            let saved = UserDefaults.standard.string(forKey: JuktoConstants.Keys.defaultFormat).flatMap(OutputFormat.init(rawValue:))
            o.format = (saved?.isAudio == false) ? saved! : .mp4
            o.resolution = .best
        }
        return o
    }

    /// One click in the browser: read the page, then queue it without asking anything.
    /// If the page can't be read and there is no stream to fall back on, Jukto opens with the link so the error
    /// (or the sign-in, or the page browser) is in front of the person instead of failing silently.
    private static func download(_ req: Request, state: AppState) {
        notify(req.mode == .mp3 ? L("Getting the sound…") : L("Getting the video…"), body: req.title ?? req.page.host ?? "")
        let opts = options(for: req.mode)
        let dir = state.main.saveDirectory
        // A row appears in the list at once (the menu-bar icon shows activity too) while yt-dlp reads the page.
        let shown = VideoMetadata(title: req.title ?? req.page.host ?? L("Video"), uploader: req.page.host, duration: nil,
                                  thumbnail: nil, platform: Platform.detect(req.page), originalURL: req.page,
                                  downloadURL: req.page, maxHeight: nil)
        let row = DownloadItem(metadata: shown, options: opts, directory: dir)
        state.downloads.showPreparing(row, note: L("Reading the page…"))
        Task { @MainActor in
            do {
                // the page is often already being read: the pointer rested on the Jukto tag before the click
                let md = try await Prefetch.task(for: req.page).value
                Prefetch.forget(req.page)
                state.downloads.dropPreparing(row)
                if row.handle.isCancelled { return }              // cancelled while the page was read
                state.downloads.enqueue(md, options: opts, directory: dir)
            } catch {
                Prefetch.forget(req.page)
                state.downloads.dropPreparing(row)
                if row.handle.isCancelled { return }
                if case JuktoError.authRequired(_, _) = error {
                    fallBackToWindow(req, state: state)
                } else if let media = req.media {
                    state.downloads.enqueue(stream(req, media), options: opts, directory: dir)
                    JuktoLog.record("browser", "used the page's stream after: \(error.localizedDescription)")
                } else {
                    fallBackToWindow(req, state: state)
                }
            }
        }
    }

    private static func fallBackToWindow(_ req: Request, state: AppState) {
        state.main.options.format = req.mode == .mp3 ? .mp3 : state.main.options.format
        state.main.urlText = req.page.absoluteString
        state.main.analyze(userInitiated: true)
        MainWindow.show()
    }

    private static func notify(_ title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let c = UNMutableNotificationContent()
            c.title = title; c.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }
}
