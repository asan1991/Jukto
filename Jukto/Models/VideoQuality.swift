import Foundation

/// One video or sound stream the site offers: just what the quality list needs to know.
struct MediaStream: Equatable, Sendable {
    enum Codec: String, Sendable { case h264 = "H.264", hevc = "HEVC", vp9 = "VP9", av1 = "AV1", vp8 = "VP8", aac = "AAC", opus = "Opus", other = "" }
    var codec: Codec
    var fps: Int = 0
    var bytes: Double?
    /// The site gives the size itself; otherwise `bytes` is worked out from the bit rate, which is often too high.
    var exact = false
    /// VP9 with 10-bit colour (profile 2), which yt-dlp ranks after plain VP9 here.
    var deep = false
    var kbps: Double = 0
    var hasSound = false
    var language: String? = nil

    static func videoCodec(_ s: String) -> Codec {
        let c = s.lowercased()
        if c.hasPrefix("avc") || c.hasPrefix("h264") { return .h264 }
        if c.hasPrefix("hev") || c.hasPrefix("hvc") || c.hasPrefix("h265") { return .hevc }
        if c.hasPrefix("vp9") || c.hasPrefix("vp09") { return .vp9 }
        if c.hasPrefix("av01") || c.hasPrefix("av1") { return .av1 }
        return c.hasPrefix("vp8") || c.hasPrefix("vp08") ? .vp8 : .other
    }
    static func soundCodec(_ s: String) -> Codec {
        let c = s.lowercased()
        return c.hasPrefix("mp4a") || c.hasPrefix("aac") ? .aac : c.hasPrefix("opus") ? .opus : .other
    }
}

/// One line of the quality list: a size the video really comes in.
struct QualityChoice: Equatable, Identifiable, Sendable {
    /// The usual name of the size as a number: 2160 for every 4K video, also a 3840 × 1606 film or a vertical one.
    let size: Int
    /// The shorter side in pixels, which is what yt-dlp calls the resolution.
    let short: Int
    var streams: [MediaStream]
    var id: Int { short }

    var label: String { abs(size - short) * 20 <= size || short < size ? qualityName(size) : "\(short)p" }

    static let standard = [8640, 4320, 2880, 2160, 1440, 1080, 720, 480, 360, 240, 144]

    /// The usual size a picture of w × h belongs to: by its shorter side, or by its longer one for wide films.
    static func standardSize(width: Int?, height: Int) -> Int {
        let short = min(width ?? height, height), long = max(width ?? 0, height)
        return standard.first { Double(short) >= Double($0) * 0.95 || Double(long) >= Double($0) * 16 / 9 * 0.95 } ?? short
    }
}

/// YouTube's small pictures along the video (the ones its own seek bar shows), as sheets of tiles.
struct Storyboard: Equatable, Sendable {
    var sheets: [URL]
    var rows: Int, columns: Int
    var tileWidth: Int, tileHeight: Int
    var secondsPerTile: Double

    /// Which sheet and which tile on it show the moment `t`.
    func tile(at t: Double) -> (sheet: Int, column: Int, row: Int)? {
        guard !sheets.isEmpty, secondsPerTile > 0, rows > 0, columns > 0 else { return nil }
        let per = rows * columns
        let n = min(max(0, Int(t / secondsPerTile)), sheets.count * per - 1)
        return (n / per, n % per % columns, n % per / columns)
    }
}

/// What the site offers, read from yt-dlp's answer.
struct MediaOffer: Equatable, Sendable {
    var choices: [QualityChoice] = []       // biggest first
    var sounds: [MediaStream] = []
    var storyboard: Storyboard?

    init() {}

    init(formats: [[String: Any]], duration: Double?) {
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
        var byShort: [Int: QualityChoice] = [:]
        for f in formats {
            let v = f["vcodec"] as? String ?? "", a = f["acodec"] as? String ?? ""
            let proto = f["protocol"] as? String ?? ""
            if proto == "mhtml" {
                guard let w = num(f["width"]), let h = num(f["height"]), let r = num(f["rows"]), let c = num(f["columns"]),
                      let fps = num(f["fps"]), fps > 0, Int(w) > (storyboard?.tileWidth ?? 0) else { continue }
                let sheets = ((f["fragments"] as? [[String: Any]]) ?? []).compactMap { ($0["url"] as? String).flatMap(URL.init(string:)) }
                if !sheets.isEmpty {
                    storyboard = Storyboard(sheets: sheets, rows: Int(r), columns: Int(c), tileWidth: Int(w), tileHeight: Int(h), secondsPerTile: 1 / fps)
                }
                continue
            }
            let kbps = num(f["tbr"]) ?? 0
            let exact = num(f["filesize"]) != nil
            let bytes = num(f["filesize"]) ?? num(f["filesize_approx"]) ?? (kbps > 0 ? duration.map { kbps * 125 * $0 } : nil)
            if v == "none" {
                guard a != "none" else { continue }
                sounds.append(MediaStream(codec: MediaStream.soundCodec(a), bytes: bytes, exact: exact, kbps: kbps, language: f["language"] as? String))
            } else if let h = num(f["height"]).map({ Int($0) }), h > 0 {
                let w = num(f["width"]).map { Int($0) }, short = min(w ?? h, h)
                let s = MediaStream(codec: MediaStream.videoCodec(v), fps: Int((num(f["fps"]) ?? 0).rounded()), bytes: bytes, exact: exact,
                                    deep: v.hasPrefix("vp9.2") || v.hasPrefix("vp09.02"), kbps: kbps, hasSound: a != "none")
                byShort[short, default: QualityChoice(size: QualityChoice.standardSize(width: w, height: h), short: short, streams: [])].streams.append(s)
            }
        }
        choices = byShort.values.sorted { $0.short > $1.short }
    }

    /// The line a wish like "1080p at most" (nil = the best there is) comes to.
    func choice(for wish: Int?) -> QualityChoice? {
        guard let wish else { return choices.first }
        return choices.first { $0.size <= wish } ?? choices.last
    }

    // MARK: what will come down (the same preferences as YTDLPService.formatArgs)
    struct Estimate: Equatable { var codec: MediaStream.Codec; var fps: Int; var bytes: Double?; var exact: Bool }

    func estimate(_ c: QualityChoice, container: OutputFormat, best: Bool, playsAV1: Bool) -> Estimate? {
        var list = c.streams
        let mp4 = container == .mp4 || container == .mov
        if mp4, playsAV1 || best || c.short <= 1080 {
            let native = list.filter { $0.codec == .h264 || $0.codec == .hevc || (playsAV1 && $0.codec == .av1) }
            if !native.isEmpty { list = native }
        }
        let order: [MediaStream.Codec] = mp4 ? [.h264, .vp8, .hevc, .vp9, .av1] : [.vp9, .hevc, .h264, .vp8, .av1]
        func rank(_ s: MediaStream) -> Int { (order.firstIndex(of: s.codec) ?? order.count) * 2 + (s.deep ? 1 : 0) }
        let codecFirst = container == .mov
        guard let v = list.min(by: { a, b in
            if codecFirst, rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.fps != b.fps { return a.fps > b.fps }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.exact != b.exact { return a.exact }
            return (a.bytes ?? 0) > (b.bytes ?? 0)
        }) else { return nil }
        let sound = v.hasSound ? 0 : (soundBytes(mp4 ? .aac : .opus) ?? 0)
        return Estimate(codec: v.codec, fps: v.fps, bytes: v.bytes.map { $0 + sound }, exact: v.exact)
    }

    /// The size of the best sound track, of the given kind when there is one.
    func soundBytes(_ codec: MediaStream.Codec? = nil) -> Double? {
        let list = codec.map { c in sounds.filter { $0.codec == c } } ?? sounds
        let all = list.isEmpty ? sounds : list
        return (all.contains(where: \.exact) ? all.filter(\.exact) : all).max { $0.kbps < $1.kbps }?.bytes
    }
}
