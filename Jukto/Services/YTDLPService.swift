import Foundation
import AppKit

actor YTDLPService {
    static let shared = YTDLPService()

    func version() async -> String? {
        let out = LockedLines()
        guard let code = try? await runProcess(JuktoEnvironment.ytdlpPath, ["--version"], onOut: { out.append($0) }),
              code == 0 else { return nil }
        return out.lines.first
    }

    // MARK: analyze
    func fetchMetadata(for url: URL) async throws -> VideoMetadata {
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ytdlpPath)
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            throw JuktoError.message("Only http(s) links are supported.")
        }
        let platform = Platform.detect(url)

        if platform == .reddit, let resolved = try? await RedditResolver.resolve(url) { return resolved }

        // 0. YouTube without a sign-in: ask as the Vision Pro app only. It lists every size up to 8K, and unlike the
        //    usual set needs no JavaScript puzzle solved first, so the answer comes in half the time. It can't read
        //    a few kinds of video (made for kids, age-restricted): those go on to the normal way.
        if platform == .youtube, !CookieVault.hasLogin(.youtube) {
            do {
                return try await infoAttempt(url: url, platform: platform, extra: [], browser: nil, clients: "visionos")
            } catch let e as JuktoError {
                if Self.isFinalError(e.localizedDescription) { throw e }
            }
            if Task.isCancelled { throw CancellationError() }
        }

        // 1. the normal way (with the sign-in saved in Jukto, if any — unlocked with Touch ID)
        let first: JuktoError
        do {
            return try await infoAttempt(url: url, platform: platform, extra: [], browser: nil)
        } catch let e as JuktoError { first = e }
        if Task.isCancelled { throw CancellationError() }

        // 2. some sites only answer to a real browser: imitate Chrome's TLS/HTTP fingerprint
        if platform == .unknown,
           var md = try? await infoAttempt(url: url, platform: platform, extra: ["--impersonate", "chrome"], browser: nil) {
            md.impersonate = true
            return md
        }
        if Task.isCancelled { throw CancellationError() }

        // 3. Sites Jukto can sign in to (Instagram, YouTube, X, TikTok, Reddit) use Jukto's own saved sign-in only:
        //    no more reading other browsers' cookies, which made macOS ask for the Keychain password again and again.
        if case .authRequired = first { throw first }
        if platform == .instagram, url.path.contains("/stories/"), !CookieVault.hasLogin(.instagram) {
            throw JuktoError.authRequired(.instagram, first.localizedDescription)   // stories always need an account
        }
        if platform.supportsLogin { throw first }

        // 4. Other sites: the sign-in of the browser the person uses, only when the site actually asks for a login.
        if AuthDetector.looksLikeAuthError(first.localizedDescription) {
            for b in Self.installedBrowsers().prefix(2) {
                if Task.isCancelled { throw CancellationError() }
                if var md = try? await infoAttempt(url: url, platform: platform, extra: [], browser: b) {
                    md.browser = b
                    return md
                }
            }
        }
        throw first
    }

    /// Browsers on this Mac whose cookies yt-dlp can read: the default browser first.
    private static func installedBrowsers() -> [String] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let known: [(String, String)] = [
            ("chrome", "Google Chrome"), ("brave", "Brave Browser"), ("edge", "Microsoft Edge"),
            ("firefox", "Firefox"), ("vivaldi", "Vivaldi"), ("opera", "Opera"), ("safari", "Safari")]
        let installed = known.filter {
            fm.fileExists(atPath: "/Applications/\($0.1).app") || fm.fileExists(atPath: home + "/Applications/\($0.1).app")
        }
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)?
            .deletingPathExtension().lastPathComponent
        return (installed.filter { $0.1 == defaultApp } + installed.filter { $0.1 != defaultApp }).map(\.0)
    }

    /// yt-dlp's own choice of YouTube clients lists EVERY format, 8K included (android_vr, which used to be needed for
    /// that, is refused by YouTube since August 2026). No translated auto-captions: hundreds of them, slow to list.
    private static func youtubeArgs(clients: String = "default") -> [String] {
        ["--extractor-args", "youtube:player_client=\(clients);skip=translated_subs"]
    }

    private func infoAttempt(url: URL, platform: Platform, extra: [String], browser: String?,
                             clients: String = "default") async throws -> VideoMetadata {
        var cookies: TempCookieFile?
        if browser == nil { cookies = try await TempCookieFile.forSavedLogin(platform) }
        defer { cookies?.finish(saveBackTo: platform) }

        var args = ["-J", "--no-playlist", "--skip-download", "--socket-timeout", "20"] + extra
        if cookies != nil { args += Self.sessionArgs(platform) }
        if platform == .youtube { args += Self.youtubeArgs(clients: clients) }
        if let b = browser { args += ["--cookies-from-browser", b] }
        if let c = cookies { args += ["--cookies", c.url.path] }
        args += ["--", url.absoluteString]

        let out = LockedLines(), err = LockedLines()
        let code = try await WarmYTDLP.run(args, role: .analyze, onOut: { out.append($0) }, onErr: { err.append($0) })
        guard code == 0 else { throw Self.classify(err, platform: platform, hadCookies: cookies != nil, code: code) }
        guard let json = out.lines.last(where: { $0.hasPrefix("{") })?.data(using: .utf8) else {
            throw JuktoError.message("Couldn't read video information.")
        }
        return try VideoMetadata.parse(json, originalURL: url, platform: platform)
    }

    // MARK: download
    func download(metadata: VideoMetadata,
                  options: DownloadOptions,
                  directory: URL,
                  stamp: String,
                  handle: ProcessHandle,
                  onProgress: @escaping @Sendable (ProgressUpdate) -> Void) async throws -> URL {
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ytdlpPath)
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ffmpegPath)

        let useBrowser = metadata.browser
        let savedLogin = useBrowser == nil && metadata.cookies.isEmpty
        var cookies: TempCookieFile?
        if useBrowser == nil {
            if savedLogin { cookies = try await TempCookieFile.forSavedLogin(metadata.platform) }
            else { cookies = TempCookieFile(cookies: metadata.cookies) }
        }
        defer { if savedLogin { cookies?.finish(saveBackTo: metadata.platform) } else { cookies?.cleanup() } }

        var args: [String] = [
            "--no-playlist", "--newline", "--progress", "--no-mtime",
            // speed: parallel piece connections (-N, Settings → Speed, added per attempt below), big read buffer.
            // No --throttled-rate: on a slow connection it made yt-dlp re-extract the video (and re-run YouTube's
            // JavaScript challenge) again and again.
            "--buffer-size", "1M",
            // progress at most 4 times a second (yt-dlp otherwise prints a line for every chunk of every fragment)
            "--progress-delta", "0.25",
            "--retries", "10", "--fragment-retries", "10", "--socket-timeout", "20",
            "--progress-template",
            "download:CLIPPROG %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s",
            "--print", "after_move:CLIPPATH %(filepath)s",
            "--ffmpeg-location", JuktoEnvironment.ffmpegDirectory,
            "-P", directory.path
        ]
        // Pieces, separate video/audio streams and .part files are written to a hidden folder next to the
        // download (same disk, so the finished file is only moved): the save folder shows just the result.
        // Not for subtitles/cover only, which are found in the save folder afterwards.
        let filesOnlyJob = options.isExtrasOnly && !options.wantsExtraAudio
        let tempDir = Self.tempFolder(in: directory)
        if !filesOnlyJob, (try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)) != nil {
            args += ["-P", "temp:" + tempDir.path]
        }
        // The file name is fixed per download, so a retry or a restart continues the same partial file (yt-dlp resumes it).
        args += ["-o", outputTemplate(for: metadata, stamp: stamp)]
        args += formatArgs(options, platform: metadata.platform, maxHeight: metadata.maxShort ?? metadata.maxHeight)
        if metadata.platform == .youtube { args += ["--http-chunk-size", "10M"] }
        if let r = options.clipRange, !Self.usesLocalCut(metadata, options) {
            // Stream-copy cut: no re-encoding, so it is fast and light. It starts at the nearest keyframe.
            args += ["--download-sections", String(format: "*%.2f-%.2f", r.lowerBound, r.upperBound),
                     "--downloader-args", "ffmpeg_i:-multiple_requests 1 -probesize 5M -analyzeduration 3M -reconnect 1 -reconnect_streamed 1"]
        }
        if let c = cookies { args += ["--cookies", c.url.path] }
        if savedLogin, cookies != nil { args += Self.sessionArgs(metadata.platform) }
        if let b = useBrowser { args += ["--cookies-from-browser", b] }
        if metadata.sniffed {                       // look like the browser that found the stream
            args += ["--user-agent", JuktoConstants.browserUserAgent]
            if let ref = metadata.referer { args += ["--referer", ref.absoluteString] }
        }
        if metadata.impersonate { args += ["--impersonate", "chrome"] }
        let finalArgs = args
        // Pieces in parallel: YouTube's https streams become 10 MB ranged pieces (like yt-dlp's formats=dashy), so
        // -N applies to them too. Not for a cut streamed through ffmpeg, which reads one continuous stream.
        let sectionCut = options.clipRange != nil && !Self.usesLocalCut(metadata, options)
        let pieces = metadata.platform == .youtube && !sectionCut
        var threads = JuktoConstants.downloadThreads
        let clipLen = Self.usesLocalCut(metadata, options) ? nil : options.clipRange.map { $0.upperBound - $0.lowerBound }
        let totalLen = clipLen ?? metadata.duration

        /// `bailOnRefusal`: stop this attempt at the site's first "403 / 429" instead of letting yt-dlp retry every
        /// piece ten times (that was the long wait before a download fell back to another way).
        func attempt(_ tail: [String], threads: Int, bailOnRefusal: Bool = false) async throws -> (code: Int32, path: String?, errors: LockedLines) {
            let holder = OutputPathHolder()
            let errors = LockedLines()
            let bailed = OutputPathHolder()
            let throttle = ProgressThrottle()
            let meter = SpeedMeter()
            let code = try await WarmYTDLP.run(finalArgs + ["-N", String(threads)] + tail, role: .download, handle: handle, onOut: { raw in
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("CLIPPATH ") {
                    holder.path = String(line.dropFirst("CLIPPATH ".count))
                } else if line.hasPrefix("CLIPPROG "), let u = Self.parseProgress(line, meter: meter),
                          throttle.shouldEmit(force: (u.fraction ?? 0) >= 0.99) {
                    onProgress(u)
                }
            }, onErr: { line in
                // A trimmed clip (or a stream ffmpeg downloads) is reported by ffmpeg as `time=… size=…`: show it as progress.
                if let t = Self.ffmpegSeconds(line) {
                    if throttle.shouldEmit() {
                        let bytes = Self.ffmpegBytes(line)
                        let sp = bytes.flatMap { meter.update(bytes: $0) }
                        let frac = totalLen.flatMap { $0 > 0 ? min(0.95, t / $0) : nil }
                        onProgress(ProgressUpdate(fraction: frac,
                                                  speed: sp.map(Self.speedText) ?? "",
                                                  eta: "",
                                                  size: bytes.map(Self.sizeText) ?? ""))
                    }
                } else {
                    errors.append(line)
                    if bailOnRefusal, bailed.path == nil, Self.isThrottled(line) {
                        bailed.path = "1"
                        handle.stopCurrent()
                    }
                }
            })
            return (code, holder.path, errors)
        }

        // Reuse the analysis result: yt-dlp skips a whole second extraction, which was the long pause before
        // every download. If that saved info has gone stale, it falls back to extracting afresh.
        let plain = ["--", metadata.downloadURL.absoluteString]
        // Each plan: the arguments, and whether it fetches YouTube in parallel pieces.
        var plans: [(tail: [String], pieces: Bool)] = []
        var infoFiles: [URL] = []
        // The saved analysis can hold the site's session cookies, so it goes in a private (0700/0600) folder.
        if let box = metadata.info {
            if pieces, let split = Self.splitIntoPieces(box.data), let u = PrivateTemp.write(split, name: "info-pieces.json") {
                infoFiles.append(u); plans.append((["--load-info-json", u.path], true))
            }
            // The same analysis as one stream per format (how 1.4 downloaded): used when YouTube refuses the pieces.
            if let u = PrivateTemp.write(box.data, name: "info.json") {
                infoFiles.append(u); plans.append((["--load-info-json", u.path], false))
            }
        }
        defer { infoFiles.forEach { PrivateTemp.remove($0) } }
        // Last resort: any best video + audio, still in the chosen container (MP4 holds every codec YouTube uses, and
        // Jukto then converts it for QuickTime if needed), never MKV.
        let anyFormat = ["-f", "bv*+ba/b", "--merge-output-format", options.format == .webm ? "webm" : "mp4"]
        if metadata.platform == .youtube {
            // "Download 8K by any means": fresh extraction, then another client set,
            // then any best video+audio.
            plans.append((Self.youtubeArgs() + plain, false))
            plans.append((Self.youtubeArgs(clients: "web_embedded,android_vr") + plain, false))
            if !options.format.isAudio, !options.isExtrasOnly { plans.append((Self.youtubeArgs() + anyFormat + plain, false)) }
        } else {
            plans.append((plain, false))
            if !options.format.isAudio, !options.isExtrasOnly {
                plans.append((anyFormat + plain, false))
            }
        }

        // Subtitles / cover only: yt-dlp downloads no media, so there is no "moved file" to report: find what it wrote.
        let filesOnly = options.isExtrasOnly && !options.wantsExtraAudio
        func writtenFile() -> String? {
            let mark = "_Jukto_\(stamp)."
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            let mine = names.filter { $0.contains(mark) && !$0.hasSuffix(".part") && !$0.hasSuffix(".ytdl") }
            let pick = mine.first { $0.hasSuffix(".srt") || $0.hasSuffix(".vtt") } ?? mine.first
            return pick.map { directory.appendingPathComponent($0).path }
        }

        var result: (code: Int32, path: String?, errors: LockedLines) = (1, nil, LockedLines())
        for plan in plans {
            result = try await attempt(plan.tail, threads: threads, bailOnRefusal: plan.pieces)
            if handle.isCancelled { break }
            if filesOnly, result.code == 0 { result.path = writtenFile(); break }
            if result.code == 0, let p = result.path, FileManager.default.fileExists(atPath: p) { break }
            // A sign-in problem, a removed video, a full disk… are not fixed by trying again: stop at once.
            let text = result.errors.lines.joined(separator: " ")
            if AuthDetector.looksLikeAuthError(text) || Self.isFinalError(text) { break }
            // The site pushed back on so many connections: carry on (the partial file is kept) with a few.
            if Self.isThrottled(text) { threads = min(threads, 4) }
        }

        if handle.isCancelled { Self.removeLeftovers(in: tempDir, stamp: stamp); throw CancellationError() }
        if result.code == 0 { Self.removeLeftovers(in: tempDir, stamp: stamp) }
        if filesOnly, result.code == 0, result.path == nil {
            throw JuktoError.message("Nothing was saved: this video has no subtitles or cover in the chosen form.")
        }
        guard result.code == 0, let path = result.path, FileManager.default.fileExists(atPath: path) else {
            throw Self.classify(result.errors, platform: metadata.platform, hadCookies: cookies != nil, code: result.code)
        }
        return URL(fileURLWithPath: path)
    }

    // MARK: helpers
    /// Hidden folder (in the save folder) for the pieces and partial files of running downloads.
    nonisolated static func tempFolder(in directory: URL) -> URL {
        directory.appendingPathComponent(".Jukto partial downloads", isDirectory: true)
    }

    /// Removes what one download left in the hidden folder (and the folder once it is empty).
    nonisolated static func removeLeftovers(in folder: URL, stamp: String) {
        let fm = FileManager.default
        let mark = "_Jukto_\(stamp)."
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.contains(mark) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
        if ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? ["x"]).isEmpty { try? fm.removeItem(at: folder) }
    }

    /// On launch: pieces of downloads that will never continue (older than 3 days) are deleted.
    nonisolated static func removeStaleLeftovers(in directory: URL) {
        let fm = FileManager.default
        let folder = tempFolder(in: directory)
        let old = Date().addingTimeInterval(-3 * 24 * 3600)
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let u = folder.appendingPathComponent(name)
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if d < old { try? fm.removeItem(at: u) }
        }
        if ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? ["x"]).isEmpty { try? fm.removeItem(at: folder) }
    }


    /// Trimming: download the whole video with yt-dlp's own fast downloader and cut it on the Mac, instead of
    /// streaming just the section through ffmpeg. ffmpeg reads a site like YouTube over one slow connection (often
    /// barely faster than real time), so for short videos, or clips that are a large part of the video, the whole
    /// file arrives much sooner. Long videos with a short clip still stream only the section.
    nonisolated static func usesLocalCut(_ m: VideoMetadata, _ o: DownloadOptions) -> Bool {
        guard let r = o.clipRange, let d = m.duration, d > 0, !m.sniffed else { return false }
        let share = (r.upperBound - r.lowerBound) / d
        let tall = (o.resolution == .best ? (m.maxHeight ?? 1080) : (o.exactShort ?? o.resolution.rawValue)) > 1080
        let limit: Double = o.format.isAudio ? 3_600 : (tall ? 240 : 900)   // seconds of video worth fetching whole
        return share >= 0.5 || d <= limit
    }

    nonisolated static func isThrottled(_ text: String) -> Bool {
        let l = text.lowercased()
        return ["http error 403", "http error 429", "too many requests"].contains { l.contains($0) }
    }

    /// The saved analysis with YouTube's single-file (https) streams rewritten as 10 MB pieces fetched with `&range=`,
    /// exactly as yt-dlp's own `formats=dashy` does, so yt-dlp downloads them over -N connections at once.
    /// Returns nil when nothing was changed (or the JSON can't be read): the original analysis is used then.
    nonisolated static func splitIntoPieces(_ data: Data, pieceSize: Int = 10 << 20) -> Data? {
        guard var info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var formats = info["formats"] as? [[String: Any]] else { return nil }
        var changed = false
        for i in formats.indices {
            let f = formats[i]
            guard let proto = f["protocol"] as? String, proto == "https" || proto == "http",
                  let url = f["url"] as? String, url.contains("googlevideo.com"), url.contains("?"),
                  !url.contains("&range="), !url.contains("?range="),
                  f["is_from_start"] == nil,
                  let size = (f["filesize"] as? NSNumber)?.intValue, size > pieceSize else { continue }
            var pieces: [[String: Any]] = []
            var start = 0
            while start < size {
                pieces.append(["url": "\(url)&range=\(start)-\(min(start + pieceSize - 1, size - 1))"])
                start += pieceSize
            }
            var g = f
            g["protocol"] = "http_dash_segments"
            g["fragments"] = pieces
            g.removeValue(forKey: "downloader_options")
            formats[i] = g
            changed = true
        }
        guard changed else { return nil }
        info["formats"] = formats
        info.removeValue(forKey: "requested_formats")   // chosen again from the formats above
        return try? JSONSerialization.data(withJSONObject: info)
    }

    /// Errors that another extraction attempt cannot fix.
    private static let finalMarkers = [
        "unsupported url", "video unavailable", "has been removed", "is not available in your country",
        "no space left on device", "permission denied", "read-only file system", "drm", "http error 404",
        "http error 410", "this live event will begin", "premieres in", "is offline"
    ]
    static func isFinalError(_ text: String) -> Bool {
        let l = text.lowercased()
        return finalMarkers.contains { l.contains($0) }
    }

    /// Instagram ties a session to the browser that created it: send the same browser identity Jukto signed in with,
    /// so the saved session is not flagged as suspicious and thrown away.
    private static func sessionArgs(_ p: Platform) -> [String] {
        p == .instagram ? ["--user-agent", JuktoConstants.browserUserAgent] : []
    }

    private static func classify(_ err: LockedLines, platform: Platform, hadCookies: Bool, code: Int32) -> JuktoError {
        let msg = err.lastError ?? "yt-dlp exited with code \(code)"
        if platform.supportsLogin, AuthDetector.looksLikeAuthError(err.lines.joined(separator: " ")) {
            if !hadCookies { return .authRequired(platform, msg) }
            return .message(msg + "\n\nYour saved \(platform.displayName) sign-in may have expired. Sign in again from Settings → Accounts.")
        }
        return .message(msg)
    }

    /// 14-30-22_15-11-2026  (HH-mm-ss_dd-MM-yyyy, 24-hour)
    nonisolated static func makeStamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH-mm-ss_dd-MM-yyyy"
        return f.string(from: Date())
    }

    /// [OriginalName]_Jukto_HH-mm-ss_DD-MM-YYYY
    private func outputTemplate(for m: VideoMetadata, stamp: String) -> String {
        let suffix = "_Jukto_\(stamp)"
        if m.platform == .reddit || m.sniffed {      // no useful title from the stream URL itself
            let safe = m.title.sanitizedFilename.replacingOccurrences(of: "%", with: "%%")
            return "\(safe.isEmpty ? "video" : safe)\(suffix).%(ext)s"
        }
        return "%(title).100B\(suffix).%(ext)s"
    }

    private static func safeCode(_ s: String) -> String? {
        let c = s.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return c.isEmpty ? nil : c
    }

    /// "Max" sorts by highest resolution (8K when the site offers it), then frame rate.
    private func formatArgs(_ o: DownloadOptions, platform: Platform, maxHeight: Int? = nil) -> [String] {
        // yt-dlp's "res" is the shorter side of the picture, so a vertical 1080 × 1920 video counts as 1080.
        let target: Int? = o.resolution == .best ? nil : (o.exactShort ?? o.resolution.rawValue)
        let res = target.map { "res:\($0)" } ?? "res"
        let lang = o.audioTrack.flatMap { $0 == "*" ? nil : Self.safeCode($0) }
        let allAudio = o.audioTrack == "*" && !o.format.isAudio

        var args: [String]
        if o.isExtrasOnly {
            // No video: the original sound track as it is (taken out of the file, not converted) and/or subtitle and cover files.
            if o.wantsExtraAudio {
                args = ["-f", lang.map { "ba[language^=\($0)]/ba/b" } ?? "ba/b", "-x", "--audio-format", "best"]
            } else {
                args = ["--skip-download"]
            }
            if o.subtitleMode != .off, let code = o.subtitleCode.flatMap(Self.safeCode) {
                args += ["--write-subs"]
                if o.subtitleIsAuto { args += ["--write-auto-subs"] }
                args += ["--sub-langs", code, "--convert-subs", o.subtitleMode == .vtt ? "vtt" : "srt"]
            }
            if o.coverMode != .off { args += ["--write-thumbnail", "--convert-thumbnails", "jpg"] }
            return args
        }
        switch o.format {
        case .mp3:
            let sel = lang.map { "ba[language^=\($0)]/ba/b" } ?? "ba/b"
            args = ["-f", sel, "-x", "--audio-format", "mp3", "--audio-quality", "0"]
        default:
            // One file at the chosen height: take a ready-made single stream when the site has one at exactly that
            // height; otherwise download video + audio in parallel and merge losslessly into ONE file.
            let ext = o.format == .webm ? "webm" : "mp4"
            let single = target.flatMap { !allAudio && lang == nil ? "b[height=\($0)][ext=\(ext)]/" : nil } ?? ""
            let merged = allAudio ? "bv*+mergeall[vcodec=none]/bv*+ba/b"
                : (lang.map { "bv*+ba[language^=\($0)]/bv*+ba/b" } ?? "bv*+ba/b")
            // Finder / QuickTime-playable first (H.264 / HEVC video + AAC sound): such a file needs NO conversion at all.
            // Applies to "Max" and to 1080p and below; an explicit 1440p / 4K / 8K takes the original streams
            // (YouTube only has those as VP9 / AV1), so nothing stands between you and the full resolution.
            // On a Mac that decodes AV1 in hardware (M3 and newer), AV1 plays in Finder too, so it counts as native
            // and 1440p / 4K / 8K come down ready to play. Elsewhere those heights exist only as VP9 / AV1 on YouTube:
            // an explicit 1440p+ then takes the original streams and is converted (the one case that still needs it).
            let av1 = MediaSupport.playsAV1
            let wantNative = (o.format == .mp4 || o.format == .mov) && lang == nil && !allAudio
                && (av1 || (target ?? 0) <= 1080)
            // Instagram: H.264 / HEVC only and at whatever height it has, because Instagram's AV1 / VP9 files often
            // don't play in Finder even on Macs that decode AV1, and saving a file that plays as it is beats converting.
            let instagram = platform == .instagram
            let nativeV = (av1 && !instagram) ? "bv*[vcodec~='^(avc|h264|hev|hvc|av01)']" : "bv*[vcodec~='^(avc|h264|hev|hvc)']"
            // The playable streams are preferred only when they reach the height asked for (for "Max": the highest the
            // video has). Many YouTube videos have 4K only as VP9: without this, "Max" quietly fell back to the
            // H.264 / AV1 1080p, so the 4K never came down.
            let wanted = target.map { min($0, maxHeight ?? $0) } ?? maxHeight
            let reach = instagram ? "" : (wanted.map { "[height>=\($0)][width>=?\($0)]" } ?? "")
            let native = wantNative ? "\(nativeV)\(reach)+ba[acodec~='^(mp4a|aac)']/\(nativeV)\(reach)+ba/" : ""
            let sel = single + native + merged
            switch o.format {
            case .mp4:
                // -S prefers H.264/AAC streams when the site has them, so files are Finder/QuickTime-playable
                // without any re-encoding. If only VP9/AV1 is available, it downloads as-is (no conversion).
                // Instagram also serves VP9/AV1, which Finder and Quick Look (space bar) can't play: H.264 first there.
                let sort = platform == .instagram ? "vcodec:h264,\(res),fps,acodec:aac" : "\(res),fps,vcodec:h264,acodec:aac"
                args = ["-f", sel, "-S", sort, "--merge-output-format", "mp4"]
            case .mov:
                // The size that was chosen, and H.264 before more frames a second. A .mov can't hold VP9 / AV1, so it
                // comes down as MP4 and FFmpegService.makePlayableIfNeeded turns it into a .mov (copied when it is
                // H.264 / HEVC, else converted).
                args = ["-f", sel, "-S", "\(res),vcodec:h264,fps,acodec:aac", "--merge-output-format", "mp4"]
            default:
                args = ["-f", sel, "-S", "\(res),fps,vcodec:vp9,acodec:opus", "--merge-output-format", "webm"]
            }
            if allAudio { args += ["--audio-multistreams"] }

            if o.subtitleMode != .off, let code = o.subtitleCode.flatMap(Self.safeCode) {
                // Inside the video only: without --write-subs yt-dlp removes the subtitle file once it is in the video.
                let inside = o.subtitleMode == .embed && o.format != .mov
                if !inside { args += ["--write-subs"] }
                if o.subtitleIsAuto { args += ["--write-auto-subs"] }
                args += ["--sub-langs", code]
                if inside {
                    args += ["--embed-subs", "--sub-format", "srt/vtt/best"]
                } else {                                    // separate .srt / .vtt next to the video
                    args += ["--convert-subs", o.subtitleMode == .vtt ? "vtt" : "srt"]
                }
            }
        }

        switch o.coverMode {
        case .off: break
        case .file: args += ["--write-thumbnail", "--convert-thumbnails", "jpg"]
        case .embed:
            if o.format == .webm { args += ["--write-thumbnail", "--convert-thumbnails", "jpg"] }   // webm can't hold cover art
            else { args += ["--embed-thumbnail", "--convert-thumbnails", "jpg"] }
        }
        return args
    }

    /// Seconds from an ffmpeg stats line (`… time=00:00:12.34 …`).
    private static func ffmpegSeconds(_ line: String) -> Double? {
        guard let r = line.range(of: "time=") else { return nil }
        let p = line[r.upperBound...].prefix(while: { !$0.isWhitespace }).split(separator: ":")
        guard p.count == 3, let h = Double(p[0]), let m = Double(p[1]), let s = Double(p[2]), h >= 0 else { return nil }
        return h * 3600 + m * 60 + s
    }

    /// Bytes from an ffmpeg stats line (`… size=   1536kB …`).
    private static func ffmpegBytes(_ line: String) -> Double? {
        guard let r = line.range(of: "size=") else { return nil }
        let tok = line[r.upperBound...].drop(while: { $0 == " " }).prefix(while: { !$0.isWhitespace })
        let digits = tok.prefix(while: { $0.isNumber })
        guard let n = Double(digits) else { return nil }
        let unit = tok.dropFirst(digits.count).lowercased()
        if unit.hasPrefix("k") { return n * 1024 }
        if unit.hasPrefix("m") { return n * 1_048_576 }
        if unit.hasPrefix("g") { return n * 1_073_741_824 }
        return n
    }

    private static func speedText(_ bps: Double) -> String {
        ByteCountFormatter.string(fromByteCount: bps.isFinite ? Int64(min(max(0, bps), 1e15)) : 0, countStyle: .file) + "/s"
    }
    private static func sizeText(_ bytes: Double) -> String {
        ByteCountFormatter.string(fromByteCount: bytes.isFinite ? Int64(min(max(0, bytes), 1e15)) : 0, countStyle: .file)
    }

    private static func parseProgress(_ line: String, meter: SpeedMeter) -> ProgressUpdate? {
        let p = line.split(separator: " ").map(String.init)
        guard p.count >= 6 else { return nil }
        let downloaded = Double(p[1]), total = Double(p[2]) ?? Double(p[3])
        // yt-dlp sometimes has no speed / ETA for a line: work them out so the status never goes blank.
        var speed = Double(p[4])
        if speed == nil, let d = downloaded { speed = meter.update(bytes: d) }
        var eta = Double(p[5])
        if eta == nil, let t = total, let d = downloaded, let s = speed, s > 0, t > d { eta = (t - d) / s }
        var fraction: Double?
        if let d = downloaded, let t = total, t > 0 { fraction = min(0.99, d / t) }
        return ProgressUpdate(fraction: fraction,
                              speed: speed.map(speedText) ?? "",
                              eta: eta.map { $0.timecode } ?? "",
                              size: downloaded.map(sizeText) ?? "")
    }
}
