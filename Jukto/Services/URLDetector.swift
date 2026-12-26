import Foundation

enum URLDetector {
    static func firstURL(in text: String) -> URL? {
        let types = NSTextCheckingResult.CheckingType.link.rawValue
        guard let det = try? NSDataDetector(types: types) else { return nil }
        let matches = det.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return matches.compactMap(\.url).first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }
}

extension URLDetector {
    /// False for a site / channel / profile / feed page that has no particular video in it
    /// (e.g. youtube.com, youtube.com/@name, instagram.com/name). Unknown sites: false only for the bare home page.
    static func pointsToVideo(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        let parts = url.path.split(separator: "/").map { String($0).lowercased() }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func hasQuery(_ name: String) -> Bool { query.contains { $0.name == name && !($0.value ?? "").isEmpty } }

        switch Platform.detect(url) {
        case .youtube:
            if host == "youtu.be" || host.hasSuffix(".youtu.be") { return !parts.isEmpty }
            guard let first = parts.first else { return false }
            if first == "watch" { return hasQuery("v") }
            return ["shorts", "live", "embed", "v", "clip"].contains(first) && parts.count >= 2
        case .instagram:
            guard let first = parts.first else { return false }
            if ["p", "reel", "reels", "tv", "stories"].contains(first) { return parts.count >= 2 }
            if first == "share" { return parts.count >= 3 }
            return parts.count >= 3 && ["p", "reel", "tv"].contains(parts[1])      // /username/reel/ID
        case .twitter:
            if let i = parts.firstIndex(where: { $0 == "status" || $0 == "statuses" }) { return i + 1 < parts.count }
            return parts.count >= 3 && parts[0] == "i" && parts[1] == "videos"
        case .tiktok:
            if host.hasPrefix("vm.") || host.hasPrefix("vt.") { return !parts.isEmpty }
            if let i = parts.firstIndex(where: { $0 == "video" || $0 == "photo" }) { return i + 1 < parts.count }
            guard let first = parts.first else { return false }
            return ["t", "v", "embed"].contains(first) && parts.count >= 2
        case .reddit:
            if host == "redd.it" || host.hasSuffix(".redd.it") { return !parts.isEmpty }
            if let i = parts.firstIndex(of: "comments") { return i + 1 < parts.count }
            if let i = parts.firstIndex(of: "s") { return i + 1 < parts.count }
            return false
        case .unknown:
            return unknownSitePointsToVideo(parts: parts, query: query)
        }
    }

    /// Any other site: a page counts as one video only when its address carries something that names one,
    /// e.g. an id (vimeo.com/123456, dailymotion.com/video/x8abc1, bbc.com/news/videos/c0abc12),
    /// a video parameter (?v=…, ?id=…) or a long title slug (site.com/shows/the-name-of-the-episode).
    /// Section pages such as bbc.com/video, site.com/videos, site.com/tv or site.com/live do not:
    /// those open in the page browser straight away so the person can choose a video there.
    static func unknownSitePointsToVideo(parts: [String], query: [URLQueryItem]) -> Bool {
        let videoParams: Set<String> = ["v", "id", "vid", "video", "videoid", "video_id", "clip", "clipid", "episode", "media", "mediaid", "watch"]
        if query.contains(where: { videoParams.contains($0.name.lowercased()) && !($0.value ?? "").isEmpty }) { return true }
        guard let last = parts.last else { return false }
        if parts.contains(where: { $0.contains(where: \.isNumber) }) { return true }
        let ext = (last as NSString).pathExtension.lowercased()
        if ["mp4", "m4v", "mov", "webm", "mkv", "m3u8", "mpd", "mp3", "m4a", "html", "htm", "php"].contains(ext) { return true }
        let words = last.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == "." || $0 == "+" })
        return words.count >= 3 && last.count >= 16            // a title slug, not a section name
    }
}

extension URLDetector {
    /// YouTube's cover pictures can be guessed from the address, so there is something to look at right away:
    /// the large one, which nearly every video has, then the small one, which every video has.
    static func earlyPictures(_ url: URL) -> [URL] {
        guard Platform.detect(url) == .youtube else { return [] }
        let parts = url.path.split(separator: "/").map(String.init)
        let id: String?
        if (url.host ?? "").lowercased().hasSuffix("youtu.be") { id = parts.first }
        else if parts.first == "watch" { id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?.value }
        else { id = parts.count >= 2 && ["shorts", "live", "embed", "v"].contains(parts[0]) ? parts[1] : nil }
        guard let id, id.count == 11, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return [] }
        return ["hq720", "mqdefault"].compactMap { URL(string: "https://i.ytimg.com/vi/\(id)/\($0).jpg") }
    }
}
