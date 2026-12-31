import Foundation

struct SubtitleTrack: Identifiable, Equatable, Hashable {
    let code: String
    let name: String
    let isAuto: Bool
    var id: String { (isAuto ? "auto:" : "sub:") + code }
}

/// The raw `yt-dlp -J` answer, kept so the download can reuse it instead of extracting the page a second time.
/// Compared by identity so SwiftUI never has to compare megabytes of JSON.
final class InfoBox: Equatable, @unchecked Sendable {
    let data: Data
    init(_ data: Data) { self.data = data }
    static func == (a: InfoBox, b: InfoBox) -> Bool { a === b }
}

struct VideoMetadata: Equatable {
    var title: String
    var uploader: String?
    var duration: Double?
    var thumbnail: URL?
    var platform: Platform
    var originalURL: URL
    /// What is actually handed to yt-dlp (differs from originalURL for Reddit).
    var downloadURL: URL
    /// The best size by its usual name (2160 for 4K, also when the film is only 1606 lines high)…
    var maxHeight: Int?
    /// …and its shorter side in pixels. nil for a download continued from an earlier version.
    var maxShort: Int? = nil
    var offer = MediaOffer()
    var subtitleTracks: [SubtitleTrack] = []
    /// Language codes of the separate audio tracks the site offers (e.g. dubbed YouTube audio).
    var audioLanguages: [String] = []
    /// Set for streams found by the capture browser (page URL used as Referer, cookies from that session).
    var referer: URL? = nil
    var cookies: [StoredCookie] = []
    var sniffed = false
    /// True when the site only answered once yt-dlp imitated a real browser.
    var impersonate = false
    /// Browser whose sign-in (cookies) was needed to read the page, e.g. "chrome".
    var browser: String? = nil
    /// Analysis JSON of a single video (nil for playlists / carousels / captured streams → normal extraction).
    var info: InfoBox? = nil
}

extension VideoMetadata {
    /// The track to start with: the Mac's language, else any real subtitles, else automatic ones.
    var preferredSubtitles: SubtitleTrack? {
        let sys = Locale.current.language.languageCode?.identifier ?? "\u{0}"
        return subtitleTracks.first { !$0.isAuto && $0.code.hasPrefix(sys) }
            ?? subtitleTracks.first { !$0.isAuto } ?? subtitleTracks.first
    }

    /// Reads the `yt-dlp -J` answer. Lenient about everything but the outermost shape, so odd JSON can't break analysis.
    static func parse(_ data: Data, originalURL: URL, platform: Platform) throws -> VideoMetadata {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw JuktoError.message(L("Couldn't read video information."))
        }
        // Carousels / playlists: use the first entry.
        let root = (obj["entries"] as? [Any])?.compactMap { $0 as? [String: Any] }.first ?? obj
        func text(_ key: String) -> String? { (root[key] as? String) ?? (obj[key] as? String) }
        let duration = ((root["duration"] ?? obj["duration"]) as? NSNumber)?.doubleValue
        let formats = (root["formats"] as? [[String: Any]]) ?? []
        let offer = MediaOffer(formats: formats, duration: duration)
        var md = VideoMetadata(
            title: text("title") ?? L("Untitled"),
            uploader: (root["uploader"] as? String) ?? (root["channel"] as? String) ?? (obj["uploader"] as? String),
            duration: duration,
            thumbnail: text("thumbnail").flatMap(URL.init(string:)),
            platform: platform,
            originalURL: originalURL,
            downloadURL: originalURL,
            maxHeight: offer.choices.first?.size
        )
        md.offer = offer
        md.maxShort = offer.choices.first?.short
        if obj["entries"] == nil, !formats.isEmpty { md.info = InfoBox(data) }
        (md.subtitleTracks, md.audioLanguages) = extras(root)
        return md
    }

    /// Subtitle tracks and audio languages.
    private static func extras(_ root: [String: Any]) -> (subs: [SubtitleTrack], langs: [String]) {
        let videoLang = (root["language"] as? String)?.lowercased()
        func displayName(_ code: String, _ v: Any?) -> String {
            if let n = (v as? [[String: Any]])?.compactMap({ $0["name"] as? String }).first, !n.isEmpty { return n }
            return Localization.shared.language.locale.localizedString(forIdentifier: code) ?? code
        }

        var tracks: [SubtitleTrack] = []
        if let subs = root["subtitles"] as? [String: Any] {
            for (code, v) in subs where code != "live_chat" {
                tracks.append(SubtitleTrack(code: code, name: displayName(code, v), isAuto: false))
            }
        }
        tracks.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        // Auto captions come in hundreds of translations; keep only the video's own spoken language.
        if let auto = root["automatic_captions"] as? [String: Any] {
            var autoTracks: [SubtitleTrack] = []
            for (code, v) in auto {
                let isOriginal = code.hasSuffix("-orig") || (videoLang != nil && code.lowercased() == videoLang)
                if isOriginal { autoTracks.append(SubtitleTrack(code: code, name: L("{0} (auto)", displayName(code, v)), isAuto: true)) }
            }
            autoTracks.sort { $0.name < $1.name }
            tracks += autoTracks
        }

        var langs = Set<String>()
        for f in (root["formats"] as? [[String: Any]]) ?? [] {
            if (f["vcodec"] as? String) == "none", let l = f["language"] as? String, !l.isEmpty { langs.insert(l) }
        }
        return (Array(tracks.prefix(60)), langs.sorted())
    }
}
