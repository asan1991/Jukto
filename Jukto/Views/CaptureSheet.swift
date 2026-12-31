import SwiftUI
import WebKit
import Combine
import Security

struct CaptureRequest: Identifiable {
    let url: URL
    /// True when the link had no particular video in it: the page opens so the person can choose one.
    var choosing = false
    var id: String { url.absoluteString }
}

/// Ad blocking for the capture browser ONLY, using WebKit's built-in content blocking (the same mechanism Safari's
/// ad blockers use). The rules are a static file inside the app: nothing is downloaded or updated over the network,
/// nothing is loaded when the app starts, and nothing runs unless this window is open.
/// The ad-server list is derived from EasyList (see THIRD_PARTY_NOTICES.md).
enum AdBlock {
    static var identifier: String { "JuktoAdBlock-" + JuktoConstants.appVersion }
    static func rulesJSON() -> String? {
        try? String(contentsOfFile: JuktoConstants.resourcesPath + "/adblock.json", encoding: .utf8)
    }
}

struct SniffedStream: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let kind: String
    /// The page (or embedded player frame) that requested it.
    var frame: String = ""
    var host: String { url.host ?? "" }
}

/// A small private browser for sites yt-dlp can't read. You open the page and press play; Jukto watches which
/// video streams the page itself requests (HLS .m3u8, DASH .mpd, plain .mp4/.webm/.mov) and lets you download one.
/// Nothing is persisted (non-persistent data store). DRM-protected streams are detected and cannot be downloaded.
@MainActor
final class CaptureController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let pageURL: URL
    let webView: WKWebView
    @Published var streams: [SniffedStream] = []
    @Published var drmDetected = false
    /// The stream of the video that is actually playing on the page: the only one offered for download.
    @Published var playing: SniffedStream?
    /// A video started playing from a blob: (streamed) source before its playlist was seen: the next playlist
    /// that frame loads within a few seconds is the one.
    private var awaitingPlaylist: (frame: String, at: Date)?
    @Published var isLoading = true
    /// Ad blocking is off by default (some sites serve their video from a host that is also on the ad list, and
    /// some players stall when their ads are blocked); ticking it reloads the page with the list.
    @Published var blockAds = false {
        didSet { guard blockAds != oldValue else { return }; applyAdBlock(); webView.reload() }
    }
    private var adList: WKContentRuleList?
    @Published var currentHost = ""
    /// The address the page is showing right now (also changes inside single-page sites such as YouTube).
    @Published var currentURL: URL?
    private var seen = Set<String>()
    private let contentController: WKUserContentController
    private var urlObserver: AnyCancellable?

    init(url: URL) {
        pageURL = url
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        // Players must be able to start (some only work after autoplay) and go full screen, like in Safari.
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsAirPlayForMediaPlayback = true
        cfg.preferences.isElementFullscreenEnabled = true
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Self.snifferJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.userContentController = ucc
        contentController = ucc
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        ucc.add(self, name: "jukto")            // removed again in stop() to break the retain cycle
        webView.customUserAgent = JuktoConstants.browserUserAgent
        webView.navigationDelegate = self
        webView.uiDelegate = self
        urlObserver = webView.publisher(for: \.url).sink { [weak self] u in self?.currentURL = u }
        loadWithAdBlock()
    }

    /// The page opens at once. If the ad-block rules were compiled before they are attached first (instant);
    /// otherwise they are compiled in the background, once, and take effect as soon as they are ready.
    private func loadWithAdBlock() {
        WKContentRuleListStore.default()?.lookUpContentRuleList(forIdentifier: AdBlock.identifier) { list, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.adList = list
                if let list, self.blockAds { self.contentController.add(list) }
                self.webView.load(URLRequest(url: self.pageURL))
                if list == nil { self.compileAdBlock() }
            }
        }
    }

    private func compileAdBlock() {
        guard let json = AdBlock.rulesJSON() else { return }
        WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: AdBlock.identifier, encodedContentRuleList: json) { list, _ in
            Task { @MainActor [weak self] in
                guard let self, let list else { return }
                self.adList = list
                if self.blockAds { self.contentController.add(list) }
            }
        }
    }

    private func applyAdBlock() {
        contentController.removeAllContentRuleLists()
        if blockAds, let adList { contentController.add(adList) }
    }

    /// The stream to fall back on when yt-dlp can't read the page itself: the newest playlist (HLS / DASH) the page
    /// loaded, else the newest plain video file.
    func bestStream() -> SniffedStream? {
        playing ?? streams.last { $0.kind == "HLS" || $0.kind == "DASH" } ?? streams.last
    }

    private static func isPlaylist(_ s: SniffedStream) -> Bool { s.kind == "HLS" || s.kind == "DASH" }

    /// What the window offers: the video that plays; if the page's player won't start (some players stall when
    /// their ads are blocked), the playlist the page's own player loaded for its video.
    var offered: (stream: SniffedStream, isPlaying: Bool)? {
        if let p = playing { return (p, true) }
        if let p = streams.last(where: { Self.isPlaylist($0) }) { return (p, false) }
        return nil
    }

    /// Called when a <video> on the page starts playing. A plain file source is that video; a streamed (blob:)
    /// source is fed from the playlist its frame loaded, so the newest playlist of that frame is taken.
    private func videoStartedPlaying(src: String, frame: String) {
        if let url = URL(string: src), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            if let known = streams.last(where: { $0.url == url }) { playing = known; return }
            let s = SniffedStream(url: url, kind: Self.kind(of: url), frame: frame)
            if seen.insert(src).inserted { streams.append(s) }
            playing = s
            return
        }
        if let p = streams.last(where: { Self.isPlaylist($0) && $0.frame == frame })
            ?? streams.last(where: { Self.isPlaylist($0) }) {
            playing = p
        } else {
            awaitingPlaylist = (frame, Date())
        }
    }

    func stop() {
        urlObserver = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "jukto")
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)     // also stops any playing media
    }

    // MARK: messages from the page script
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        if kind == "drm" { drmDetected = true; return }
        let frame = (body["frame"] as? String).map { String($0.prefix(2000)) } ?? ""
        if kind == "playing" {
            videoStartedPlaying(src: (body["src"] as? String) ?? "", frame: frame)
            return
        }
        guard kind == "media", let s = body["url"] as? String, s.count < 2000,
              let url = URL(string: s), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              streams.count < 40, seen.insert(s).inserted else { return }
        let stream = SniffedStream(url: url, kind: Self.kind(of: url), frame: frame)
        streams.append(stream)
        if Self.isPlaylist(stream), let w = awaitingPlaylist, Date().timeIntervalSince(w.at) < 8,
           w.frame.isEmpty || w.frame == frame {
            playing = stream; awaitingPlaylist = nil
        }
    }

    private static func kind(of url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "m3u8": return "HLS"
        case "mpd": return "DASH"
        case "mp4", "m4v": return "MP4"
        case "webm": return "WebM"
        case "mov": return "MOV"
        default: return L("Stream")
        }
    }

    /// Builds the download job for a stream: page URL as Referer and the session's cookies for the page/stream hosts.
    func makeMetadata(for stream: SniffedStream) async -> VideoMetadata {
        let page = webView.url ?? pageURL
        let hosts = [page.host, stream.url.host].compactMap { $0?.lowercased() }
        let all = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let cookies = all.filter { c in
            let d = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
            return hosts.contains { Platform.hostMatches($0, d) }
        }.prefix(100).map { StoredCookie($0) }

        let rawTitle = (webView.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var md = VideoMetadata(
            title: rawTitle.isEmpty ? (page.host ?? "video") : rawTitle,
            uploader: page.host, duration: nil, thumbnail: nil, platform: .unknown,
            originalURL: page, downloadURL: stream.url, maxHeight: nil)
        md.referer = page; md.cookies = Array(cookies); md.sniffed = true
        return md
    }

    // MARK: navigation (http/https only, no popups)
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        let scheme = url.scheme?.lowercased() ?? ""
        // Embedded players live in frames that load about:srcdoc, blob: or data: pages. Refusing those (as before)
        // left the player empty, so no video could be chosen or found. Only the page itself is limited to http(s).
        if navigationAction.targetFrame?.isMainFrame == false {
            return ["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel
        }
        if scheme == "about" { return .allow }
        return ["http", "https"].contains(scheme) ? .allow : .cancel
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
    /// WebKit asks the app for the key that protects CryptoKeys a page stores (IndexedDB, workers, postMessage…).
    /// Without an answer it uses "<App> WebCrypto Master Key" from the login Keychain, which makes macOS ask for
    /// the Mac password. This browser keeps nothing after it closes, so a random key for this session is enough.
    @objc(_webCryptoMasterKeyForWebView:)
    nonisolated func _webCryptoMasterKey(for webView: WKWebView) -> NSData? { WebCryptoSessionKey.data }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { isLoading = true }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        currentHost = webView.url?.host ?? ""
        playing = nil; awaitingPlaylist = nil          // a new page: nothing is playing yet
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isLoading = false }

    // MARK: injected script — reports media URLs the page requests, and flags DRM (EME) usage
    private static let snifferJS = #"""
    (function () {
      if (window.__juktoSniffer) return; window.__juktoSniffer = true;
      var post = function (o) { try { window.webkit.messageHandlers.jukto.postMessage(o); } catch (e) {} };
      var pat = /\.(m3u8|mpd|mp4|m4v|webm|mov)(\?|#|$)/i;
      var seen = {};
      function report(u, via) {
        try {
          var a = new URL(u, document.baseURI).href;
          if (!/^https?:/i.test(a) || seen[a] || !pat.test(a)) return;
          seen[a] = 1; post({ kind: 'media', url: a, via: via, frame: location.href });
        } catch (e) {}
      }
      var of = window.fetch;
      if (of) window.fetch = function (i) { try { report(typeof i === 'string' ? i : (i && i.url), 'fetch'); } catch (e) {} return of.apply(this, arguments); };
      var xo = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (m, u) { try { report(u, 'xhr'); } catch (e) {} return xo.apply(this, arguments); };
      try { new PerformanceObserver(function (l) { l.getEntries().forEach(function (e) { report(e.name, 'perf'); }); }).observe({ type: 'resource', buffered: true }); } catch (e) {}
      // The video the person is watching: only a <video> that really plays (not a tiny muted preview) counts.
      document.addEventListener('playing', function (e) {
        var v = e.target;
        if (!v || v.tagName !== 'VIDEO') return;
        if ((v.videoWidth || v.clientWidth || 0) < 200 && v.muted) return;
        if (v.duration > 0 && v.duration < 3) return;            // a blank placeholder clip some players start with
        post({ kind: 'playing', src: v.currentSrc || v.src || '', frame: location.href });
      }, true);
      setInterval(function () { document.querySelectorAll('video,source,audio').forEach(function (v) { report(v.currentSrc || v.src, 'tag'); }); }, 1500);
      // Pages that wrap/serialize CryptoKeys make WebKit create "Jukto WebCrypto Master Key" in the Keychain, which
      // asks for the login password. Nothing here needs it, so those calls are refused before they reach WebKit.
      try {
        var rej = function () { return Promise.reject(new DOMException('Not allowed', 'NotSupportedError')); };
        if (window.SubtleCrypto) { SubtleCrypto.prototype.wrapKey = rej; SubtleCrypto.prototype.unwrapKey = rej; }
        var isKey = function (x) { try { return typeof CryptoKey !== 'undefined' && x instanceof CryptoKey; } catch (e) { return false; } };
        var hasKey = function (v) {
          if (isKey(v)) return true;
          if (v && typeof v === 'object') { try { for (var k in v) { if (isKey(v[k])) return true; } } catch (e) {} }
          return false;
        };
        ['put', 'add'].forEach(function (n) {
          var o = window.IDBObjectStore && IDBObjectStore.prototype[n];
          if (o) IDBObjectStore.prototype[n] = function (v) {
            if (hasKey(v)) throw new DOMException('Not allowed', 'DataCloneError');
            return o.apply(this, arguments);
          };
        });
      } catch (e) {}
      try {
        var rk = navigator.requestMediaKeySystemAccess;
        if (rk) navigator.requestMediaKeySystemAccess = function (ks) { post({ kind: 'drm', keySystem: ks }); return rk.apply(this, arguments); };
      } catch (e) {}
    })();
    """#
}

struct CaptureSheet: View {
    let url: URL
    var choosing = false
    var onPick: (VideoMetadata) -> Void
    var onPage: (URL, VideoMetadata?) -> Void = { _, _ in }
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ctl: CaptureController

    init(url: URL, choosing: Bool = false,
         onPick: @escaping (VideoMetadata) -> Void,
         onPage: @escaping (URL, VideoMetadata?) -> Void = { _, _ in }) {
        self.url = url; self.choosing = choosing; self.onPick = onPick; self.onPage = onPage
        _ctl = StateObject(wrappedValue: CaptureController(url: url))
    }

    /// The page currently open, when it is one particular video.
    private var videoPage: URL? {
        guard choosing, let u = ctl.currentURL, URLDetector.pointsToVideo(u) else { return nil }
        return u
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "scope").font(.jukto(24)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(choosing ? L("Choose the video") : L("Find the video on this page")).font(.jukto(13, .semibold))
                    Text(choosing
                         ? L("This link doesn't point to one particular video. Open the video you want on the page — a button to download it appears below. Nothing is saved from this window.")
                         : L("Press play on the video you want. Jukto downloads the video that plays — nothing else. Nothing is saved from this window."))
                        .font(.jukto(11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    if ctl.isLoading { ProgressView().controlSize(.mini) } else { Image(systemName: "globe").font(.jukto(9)) }
                    Text(ctl.currentHost.isEmpty ? "…" : ctl.currentHost).font(.juktoMono(11)).lineLimit(1)
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
            }
            .padding(14)
            Divider()
            WebViewHost(webView: ctl.webView)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if ctl.drmDetected {
                    Label(L("This page uses DRM-protected streaming. Jukto can't download protected video."),
                          systemImage: "lock.trianglebadge.exclamationmark.fill")
                        .font(.jukto(11)).foregroundStyle(Color.juktoBronze)
                }
                if let page = videoPage {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.juktoSuccess)
                        Text(L("Video page open")).font(.jukto(13))
                        Spacer()
                        Button(L("Download this video")) {
                            Task {
                                // If yt-dlp can't read this page, the stream the page played is used instead.
                                var fallback: VideoMetadata?
                                if let s = ctl.bestStream() { fallback = await ctl.makeMetadata(for: s) }
                                onPage(page, fallback); dismiss()
                            }
                        }
                            .buttonStyle(PillButtonStyle(prominent: true))
                    }
                } else if choosing {
                    Text(L("Open the video you want — then press “Download this video”."))
                        .font(.jukto(13)).foregroundStyle(.secondary)
                }
                if !choosing || videoPage == nil {
                    if let offer = ctl.offered {
                        let s = offer.stream, isPlaying = offer.isPlaying
                        HStack(spacing: 10) {
                            Image(systemName: isPlaying ? "play.circle.fill" : "film").foregroundStyle(Color.juktoSuccess)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(isPlaying ? L("Playing video · {0}", s.kind) : L("This page's video · {0}", s.kind)).font(.jukto(13))
                                Text(s.host).font(.jukto(11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button(L("Download this video")) {
                                Task {
                                    let md = await ctl.makeMetadata(for: s)
                                    onPick(md); dismiss()
                                }
                            }.buttonStyle(PillButtonStyle(prominent: true))
                        }
                        if !isPlaying && ctl.blockAds {
                            Text(L("If the video doesn't start, turn off “Block ads” below: some players wait for their ads."))
                                .font(.jukto(11)).foregroundStyle(.secondary)
                        }
                    } else if !choosing {
                        Text(ctl.streams.isEmpty
                             ? L("Press play on the video you want. Jukto downloads exactly the video that plays.")
                             : L("Press play on the video you want — only the video that plays is downloaded."))
                            .font(.jukto(13)).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Toggle(L("Block ads"), isOn: $ctl.blockAds)
                        .toggleStyle(.checkbox).font(.jukto(11))
                        .help(L("Turn off if the video doesn't appear or play: some sites serve video from ad-listed hosts"))
                    Spacer()
                    Button(L("Close")) { dismiss() }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(12)
        }
        .frame(width: 760, height: 780)
        .onDisappear { ctl.stop() }
    }
}

/// One random 128-bit key per launch for WebKit's WebCrypto key wrapping (see `_webCryptoMasterKey(for:)`).
/// Both in-app browsers use a non-persistent data store, so nothing wrapped with it outlives the app.
enum WebCryptoSessionKey {
    static let data: NSData = {
        var bytes = [UInt8](repeating: 0, count: 16)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        }
        return NSData(bytes: bytes, length: bytes.count)
    }()
}
