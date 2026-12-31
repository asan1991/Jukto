import Foundation
import VideoToolbox
import AVFoundation

/// What this Mac itself can play in Finder / QuickTime / Quick Look without any conversion.
enum MediaSupport {
    /// AV1 plays natively where the Mac decodes it in hardware (Apple M3 and newer, macOS 14+).
    static let playsAV1: Bool = VTIsHardwareDecodeSupported(0x6176_3031)    // 'av01'

    /// Off by default: a variable frame rate plays fine everywhere; only some video editors want it constant.
    static let fixFrameRateKey = "fixVariableFrameRate"
    static var fixesFrameRate: Bool { UserDefaults.standard.bool(forKey: fixFrameRateKey) }

    /// What QuickTime / Finder / Quick Look themselves (AVFoundation) say about the finished file: playable, and every
    /// video and sound track decodable on this Mac. Catches files whose codec name looks fine but still don't play,
    /// such as some Instagram videos.
    static func playsInQuickTime(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard (try? await asset.load(.isPlayable)) == true else { return false }
        let tracks = (try? await asset.load(.tracks)) ?? []
        for t in tracks where t.mediaType == .video || t.mediaType == .audio {
            if (try? await t.load(.isDecodable)) != true { return false }
        }
        return true
    }
}

enum FFmpegService {
    static func version() async -> String? {
        let out = LockedLines()
        guard let code = try? await runProcess(JuktoEnvironment.ffmpegPath, ["-version"], onOut: { out.append($0) }),
              code == 0, let first = out.lines.first else { return nil }
        let parts = first.split(separator: " ")
        return parts.count >= 3 ? String(parts[2]) : first
    }

    fileprivate static func rational(_ s: Substring) -> Double? {
        let p = s.split(separator: "/")
        guard let n = p.first.flatMap({ Double($0) }) else { return nil }
        if p.count == 2, let d = Double(p[1]), d != 0 { return n / d }
        return p.count == 1 ? n : nil
    }

    /// QuickTime, Finder and Quick Look only play H.264 or HEVC (tagged hvc1) video with AAC / MP3 / AC-3 sound inside
    /// MP4 and MOV. The top resolutions on YouTube and some other sites come as VP9 / AV1 with Opus sound: they save
    /// fine but do not play. Files that already play are left alone (no work at all); an HEVC file with the wrong tag
    /// is only relabelled (instant); anything else is converted with the Mac's hardware encoder (x264 as fallback).
    /// If the conversion fails, the original file is kept.
    static func makePlayableIfNeeded(input: URL, format: OutputFormat, handle: ProcessHandle,
                                     onStart: @escaping @Sendable () -> Void,
                                     onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard format == .mp4 || format == .mov else { return input }
        guard let pr = await probe(input), let vcodec = pr.vcodec else { return input }
        let acodec = pr.acodec

        var videoOK = vcodec == "h264" || vcodec == "hevc" || (vcodec == "av1" && MediaSupport.playsAV1)
        let audioOK = acodec == nil || ["aac", "mp3", "ac3", "eac3", "alac"].contains(acodec ?? "")
        let wrongTag = vcodec == "hevc" && pr.vtag != nil && pr.vtag != "hvc1"
        if videoOK && audioOK && !wrongTag {
            if await MediaSupport.playsInQuickTime(input) {
                if format == .mov, input.pathExtension.lowercased() != "mov" {
                    return try await rewrapPlays(input, format: format, handle: handle) ?? input
                }
                return input
            }
            // The codec looked playable, but QuickTime can't play the file. Usually it is only the packaging (a
            // fragmented / streaming MP4): re-wrap it without touching the picture or sound — seconds, no quality
            // change. Converting the picture stays the very last resort, only if even that doesn't play.
            if let file = try await rewrapPlays(input, format: format, handle: handle) { return file }
            videoOK = false
            JuktoLog.record("convert", "\(vcodec) not playable in QuickTime even re-wrapped, converting")
        }
        // Above 4K (8K, 16K) a conversion would take hours and often fails: the original is kept as it is.
        // It plays in VLC or IINA (and in QuickTime on Macs that decode AV1, where it never gets here).
        if !videoOK, let h = pr.height, h > 2160 { return input }

        guard let dur = pr.formatDur, dur > 0 else { return input }
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ffmpegPath)
        onStart()

        var rateArgs: [String] = []
        if !videoOK, let fr = pr.frameRate, fr.variable {
            rateArgs = ["-fps_mode:v:0", "cfr", "-r:v:0", String(format: "%.3f", fr.fps)]
        }
        let videoAttempts: [[String]]
        if videoOK {
            videoAttempts = [vcodec == "hevc" ? ["-tag:v:0", "hvc1"] : []]
        } else {
            videoAttempts = VideoEncoders.attempts(hevc: true, height: pr.height, spec: ":v:0").map { $0 + rateArgs }
        }
        let audioArgs = audioOK ? [] : ["-c:a", "aac", "-b:a", "192k"]

        for vArgs in videoAttempts {
            let tmp = input.deletingLastPathComponent()
                .appendingPathComponent(".jukto-\(UUID().uuidString).\(format.rawValue)")
            let args = ["-y", "-i", input.path, "-map", "0:v", "-map", "0:a?", "-map", "0:s?", "-c", "copy"]
                + vArgs + audioArgs + ["-c:s", "mov_text", "-movflags", "+faststart",
                "-progress", "pipe:1", "-nostats", tmp.path]
            let code = try await runProcess(JuktoEnvironment.ffmpegPath, args, handle: handle, onOut: { line in
                if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst("out_time_us=".count)) {
                    onProgress(min(0.99, us / 1_000_000 / dur))
                }
            })
            if handle.isCancelled { try? FileManager.default.removeItem(at: tmp); throw CancellationError() }
            if code == 0 { return try place(tmp, over: input, format: format) }
            try? FileManager.default.removeItem(at: tmp)
        }
        return input     // couldn't convert: keep the original rather than failing the download
    }

    /// Copies every stream as it is into a fresh, plain (non-fragmented, fast-start) file; keeps it only if QuickTime
    /// can play that. No re-encoding. Returns the playable file that took the place of the input, or nil.
    private static func rewrapPlays(_ input: URL, format: OutputFormat, handle: ProcessHandle) async throws -> URL? {
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ffmpegPath)
        let tmp = input.deletingLastPathComponent().appendingPathComponent(".jukto-\(UUID().uuidString).\(format.rawValue)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let args = ["-y", "-i", input.path, "-map", "0:v", "-map", "0:a?", "-c", "copy",
                    "-movflags", "+faststart", "-nostats", "-loglevel", "error", tmp.path]
        let code = try await runProcess(JuktoEnvironment.ffmpegPath, args, handle: handle)
        if handle.isCancelled { throw CancellationError() }
        guard code == 0, await MediaSupport.playsInQuickTime(tmp) else { return nil }
        return try place(tmp, over: input, format: format)
    }

    /// Puts the finished `tmp` where `input` was; a .mov asked for gets its own extension.
    private static func place(_ tmp: URL, over input: URL, format: OutputFormat) throws -> URL {
        let fm = FileManager.default
        guard format == .mov, input.pathExtension.lowercased() != "mov" else {
            _ = try fm.replaceItemAt(input, withItemAt: tmp)
            return input
        }
        let output = input.deletingPathExtension().appendingPathExtension("mov")
        try? fm.removeItem(at: output)
        try fm.moveItem(at: tmp, to: output)
        try? fm.removeItem(at: input)
        return output
    }

    /// If (and only if) the source has a variable frame rate, converts it to constant frame rate at the
    /// source's own nominal fps. On the vast majority of downloads (already CFR) this does nothing and
    /// costs only one quick ffprobe call. Hardware encoder first (fast), x264 as a fallback.
    static func fixFrameRateIfNeeded(input: URL, format: OutputFormat, handle: ProcessHandle,
                                     onStart: @escaping @Sendable () -> Void,
                                     onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard format == .mp4 || format == .mov, MediaSupport.fixesFrameRate else { return input }
        guard let pr = await probe(input), let fr = pr.frameRate, fr.variable else { return input }
        guard let dur = pr.formatDur, dur > 0 else { return input }
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ffmpegPath)
        onStart()

        let videoCodec = pr.vcodec
        let videoAttempts = VideoEncoders.attempts(hevc: videoCodec == "hevc", height: pr.height)
        let rateArgs = ["-fps_mode", "cfr", "-r", String(format: "%.3f", fr.fps)]

        for vArgs in videoAttempts {
            let tmp = input.deletingLastPathComponent()
                .appendingPathComponent(".jukto-\(UUID().uuidString).\(format.rawValue)")
            let args = ["-y", "-i", input.path, "-map", "0:v:0", "-map", "0:a?", "-map", "0:s?"]
                + vArgs + rateArgs + ["-c:a", "copy", "-c:s", "mov_text",
                "-progress", "pipe:1", "-nostats", tmp.path]
            let code = try await runProcess(JuktoEnvironment.ffmpegPath, args, handle: handle, onOut: { line in
                if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst("out_time_us=".count)) {
                    onProgress(min(0.99, us / 1_000_000 / dur))
                }
            })
            if handle.isCancelled { try? FileManager.default.removeItem(at: tmp); throw CancellationError() }
            if code == 0 {
                _ = try FileManager.default.replaceItemAt(input, withItemAt: tmp)
                return input
            }
            try? FileManager.default.removeItem(at: tmp)
        }
        return input     // couldn't convert: keep the original rather than failing the download
    }

    // MARK: one-shot probe (a single ffprobe call instead of several)
    struct MediaProbe {
        var vcodec: String?, acodec: String?, vtag: String?
        var rFps: Double?, avgFps: Double?
        var vStart: Double?, aStart: Double?, vDur: Double?, aDur: Double?
        var formatDur: Double?
        var height: Int?
        var frameRate: (variable: Bool, fps: Double)? {
            guard let a = rFps, let b = avgFps, a > 0, b > 0 else { return nil }
            return (abs(a - b) / max(a, b) > 0.02, min(a, b))
        }
    }

    /// Remembers the last probe per file (keyed by size + modification time), so the clip clean-up, the QuickTime
    /// check and the frame-rate check share ONE ffprobe run. Any change to the file invalidates it automatically.
    private final class ProbeCache: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String: (key: String, value: MediaProbe)] = [:]
        func get(_ path: String, _ key: String) -> MediaProbe? {
            lock.lock(); defer { lock.unlock() }
            return items[path].flatMap { $0.key == key ? $0.value : nil }
        }
        func set(_ path: String, _ key: String, _ v: MediaProbe) {
            lock.lock(); defer { lock.unlock() }
            if items.count > 16 { items.removeAll() }
            items[path] = (key, v)
        }
    }
    private static let probeCache = ProbeCache()

    static func probe(_ url: URL) async -> MediaProbe? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let key = "\(attrs?[.size] ?? 0)|\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|\(attrs?[.systemFileNumber] ?? 0)"
        if let hit = probeCache.get(url.path, key) { return hit }
        guard let p = await runProbe(url) else { return nil }
        probeCache.set(url.path, key, p)
        return p
    }

    private static func runProbe(_ url: URL) async -> MediaProbe? {
        let out = LockedLines()
        guard let code = try? await runProcess(JuktoEnvironment.ffprobePath,
              ["-v", "error", "-show_entries",
               "stream=codec_type,codec_name,codec_tag_string,height,r_frame_rate,avg_frame_rate,start_time,duration:format=duration",
               "-of", "json", url.path],
              onOut: { out.append($0) }), code == 0,
              let data = out.lines.joined(separator: "\n").data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func num(_ v: Any?) -> Double? {
            if let d = v as? Double { return d }
            if let s = v as? String { return Double(s) }
            return nil
        }
        var p = MediaProbe()
        if let f = root["format"] as? [String: Any] { p.formatDur = num(f["duration"]) }
        for s in (root["streams"] as? [[String: Any]]) ?? [] {
            switch s["codec_type"] as? String {
            case "video" where p.vcodec == nil:
                p.vcodec = s["codec_name"] as? String
                p.vtag = s["codec_tag_string"] as? String
                p.rFps = (s["r_frame_rate"] as? String).flatMap { rational(Substring($0)) }
                p.avgFps = (s["avg_frame_rate"] as? String).flatMap { rational(Substring($0)) }
                p.vStart = num(s["start_time"]); p.vDur = num(s["duration"])
                p.height = (s["height"] as? Int) ?? num(s["height"]).map { Int($0) }
            case "audio" where p.acodec == nil:
                p.acodec = s["codec_name"] as? String
                p.aStart = num(s["start_time"]); p.aDur = num(s["duration"])
            default: break
            }
        }
        return p
    }

    /// Cleans up a trimmed clip so it has no black / frozen / silent parts. The cut itself is a fast stream copy, which
    /// starts at the keyframe BEFORE the requested start, so video and sound can begin at different moments and the
    /// container can be longer than the clip. One ffprobe call checks this; a clip that is already clean is not touched.
    /// 1) lengths and starts agree → nothing to do. 2) otherwise the common part of video and sound is cut out
    /// frame-exactly: video re-encoded with the Mac's hardware encoder (seconds for a clip), sound copied.
    /// Any failure keeps the original file.
    static func cleanClip(input: URL, expected: Double, format: OutputFormat, handle: ProcessHandle,
                          onStart: @escaping @Sendable () -> Void,
                          onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async -> URL {
        guard expected > 0, let p = await probe(input), let fmtDur = p.formatDur else { return input }
        let starts = [p.vStart, p.aStart].compactMap { $0 }
        let fileStart = starts.min() ?? 0
        let lo = max(starts.max() ?? 0, fileStart)
        var ends: [Double] = []
        if let s = p.vStart, let d = p.vDur { ends.append(s + d) }
        if let s = p.aStart, let d = p.aDur { ends.append(s + d) }
        let hi = min(ends.min() ?? (fileStart + fmtDur), lo + expected)

        let startGap = abs((p.vStart ?? lo) - (p.aStart ?? lo))
        let endGap = ends.count == 2 ? abs(ends[0] - ends[1]) : 0
        let tooLong = fmtDur > expected + 0.75
        guard startGap > 0.08 || endGap > 0.3 || tooLong else { return input }
        guard hi - lo > 0.2, (try? JuktoEnvironment.ensureExecutable(JuktoEnvironment.ffmpegPath)) != nil else { return input }
        onStart()

        let ext = input.pathExtension.lowercased()
        let ss = String(format: "%.3f", max(0, lo - fileStart)), t = String(format: "%.3f", hi - lo)
        let isMP4 = ["mp4", "mov", "m4a"].contains(ext)
        let videoAttempts: [[String]]
        let audio: [String]
        if p.vcodec == nil || !(format == .mp4 || format == .mov) {
            videoAttempts = [["-c", "copy"]]                       // sound only / webm: trim by copy
            audio = []
        } else {
            // Re-encoded anyway, so the same pass also makes it QuickTime-playable and constant-frame-rate:
            // the later checks then find nothing to do (no second encode).
            videoAttempts = encodeAttempts(p)
            audio = audioArgs(p)
        }
        let clipLen = hi - lo
        for v in videoAttempts {
            let tmp = input.deletingLastPathComponent().appendingPathComponent(".jukto-\(UUID().uuidString).\(ext)")
            var args = ["-y", "-i", input.path, "-map", "0:v:0?", "-map", "0:a?"] + v + audio
            args += ["-ss", ss, "-t", t, "-avoid_negative_ts", "make_zero", "-shortest"]
            if isMP4 { args += ["-movflags", "+faststart"] }
            args += ["-progress", "pipe:1", "-nostats", tmp.path]
            let code = try? await runProcess(JuktoEnvironment.ffmpegPath, args, handle: handle, onOut: { line in
                if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst("out_time_us=".count)) {
                    onProgress(min(0.99, max(0, us / 1_000_000 / clipLen)))
                }
            })
            if handle.isCancelled { try? FileManager.default.removeItem(at: tmp); return input }
            if code == 0, (try? FileManager.default.replaceItemAt(input, withItemAt: tmp)) != nil { return input }
            try? FileManager.default.removeItem(at: tmp)
        }
        return input
    }

    /// Encoder attempts for a clip that is re-encoded anyway: playable codec (H.264, or HEVC tagged hvc1) and,
    /// for a variable-frame-rate source, constant frame rate.
    private static func encodeAttempts(_ p: MediaProbe) -> [[String]] {
        var rate: [String] = []
        if let fr = p.frameRate, fr.variable { rate = ["-fps_mode:v:0", "cfr", "-r:v:0", String(format: "%.3f", fr.fps)] }
        return VideoEncoders.attempts(hevc: p.vcodec == "hevc", height: p.height, spec: ":v:0").map { $0 + rate }
    }

    /// Sound QuickTime plays is copied; anything else (Opus, Vorbis…) becomes AAC.
    private static func audioArgs(_ p: MediaProbe) -> [String] {
        guard let a = p.acodec else { return [] }
        return ["aac", "mp3", "ac3", "eac3", "alac"].contains(a) ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
    }

    /// Cuts `range` out of a fully downloaded file, frame-exactly, in ONE pass (seek, then encode only the clip with
    /// the Mac's hardware encoder). Used when downloading the whole video is faster than streaming a section
    /// through ffmpeg, which sites like YouTube serve slowly. WebM / MP3 are cut by stream copy.
    static func cutPrecisely(input: URL, range: ClosedRange<Double>, format: OutputFormat, handle: ProcessHandle,
                             onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ffmpegPath)
        let p = await probe(input)
        let len = range.upperBound - range.lowerBound
        if let d = p?.formatDur, d <= len + 1 { return input }     // already cut (e.g. continued after a restart)
        let ext = input.pathExtension.lowercased()
        let isMP4 = ["mp4", "mov", "m4v"].contains(ext)
        var attempts: [([String], [String])] = []          // (video args, audio args)
        if let p, p.vcodec != nil, isMP4, format == .mp4 || format == .mov {
            attempts = encodeAttempts(p).map { ($0, audioArgs(p)) }
        }
        attempts.append((["-c", "copy"], []))              // last resort: cut at the nearest keyframe
        let ss = String(format: "%.3f", max(0, range.lowerBound)), t = String(format: "%.3f", len)
        for (v, a) in attempts {
            let tmp = input.deletingLastPathComponent().appendingPathComponent(".jukto-\(UUID().uuidString).\(ext)")
            // (no -avoid_negative_ts make_zero here: with the seek before -i and the sound copied, it shifted the
            // picture and kept the sound from 0:00, so the clip came out as long as its END time)
            var args = ["-y", "-ss", ss, "-i", input.path, "-t", t, "-map", "0:v:0?", "-map", "0:a?", "-map_metadata", "0"]
                + v + a
            if isMP4 { args += ["-movflags", "+faststart"] }
            args += ["-progress", "pipe:1", "-nostats", tmp.path]
            let code = try await runProcess(JuktoEnvironment.ffmpegPath, args, handle: handle, onOut: { line in
                if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst("out_time_us=".count)) {
                    onProgress(min(0.99, max(0, us / 1_000_000 / len)))
                }
            })
            if handle.isCancelled { try? FileManager.default.removeItem(at: tmp); throw CancellationError() }
            if code == 0 {
                _ = try FileManager.default.replaceItemAt(input, withItemAt: tmp)
                return input
            }
            try? FileManager.default.removeItem(at: tmp)
        }
        throw JuktoError.message(L("Couldn't trim the video."))
    }

    static func duration(of url: URL) async -> Double? { await probe(url)?.formatDur }

    /// Re-encodes `input` to roughly `targetMB` using a computed bitrate. Replaces the original file.
    static func compress(input: URL, format: OutputFormat, targetMB: Int,
                         handle: ProcessHandle,
                         onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try JuktoEnvironment.ensureExecutable(JuktoEnvironment.ffmpegPath)
        let size = (try? FileManager.default.attributesOfItem(atPath: input.path)[.size] as? Int64) ?? nil
        let targetBytes = Int64(targetMB) * 1_048_576
        if let size, size <= targetBytes { return input }
        guard let dur = await duration(of: input), dur > 0 else { return input }

        let totalBitrate = Double(targetBytes) * 8 * 0.93 / dur   // 7% muxing headroom
        let tmp = input.deletingLastPathComponent()
            .appendingPathComponent(".clip-\(UUID().uuidString).\(format.rawValue)")

        var args = ["-y", "-i", input.path, "-progress", "pipe:1", "-nostats"]
        switch format {
        case .mp3:
            let kbps = Int(min(320, max(32, totalBitrate / 1000)))
            args += ["-vn", "-c:a", "libmp3lame", "-b:a", "\(kbps)k"]
        case .mp4, .mov:
            let v = Int(max(100_000, totalBitrate - 128_000))
            args += ["-c:v", "libx264", "-preset", "medium", "-b:v", "\(v)", "-maxrate", "\(Int(Double(v) * 1.5))",
                     "-bufsize", "\(v * 2)", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart"]
        case .webm:
            let v = Int(max(100_000, totalBitrate - 128_000))
            args += ["-c:v", "libvpx-vp9", "-b:v", "\(v)", "-deadline", "good", "-cpu-used", "4",
                     "-c:a", "libopus", "-b:a", "128k"]
        }
        args.append(tmp.path)

        let errors = LockedLines()
        let code = try await runProcess(JuktoEnvironment.ffmpegPath, args, handle: handle, onOut: { line in
            if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst("out_time_us=".count)) {
                onProgress(min(0.99, us / 1_000_000 / dur))
            }
        }, onErr: { errors.append($0) })

        if handle.isCancelled { try? FileManager.default.removeItem(at: tmp); throw CancellationError() }
        guard code == 0 else {
            try? FileManager.default.removeItem(at: tmp)
            throw JuktoError.message(errors.lastError ?? L("ffmpeg exited with code {0}", code))
        }
        _ = try FileManager.default.replaceItemAt(input, withItemAt: tmp)
        return input
    }
}

/// Video encoders, fastest first. Apple Silicon's VideoToolbox supports a constant-quality mode (-q:v); Intel Macs'
/// does not, and the old code then fell through to x264 in software, which made trimming and conversion very slow
/// there. So Intel (and Apple Silicon too, if the first try fails) gets VideoToolbox at a fixed bitrate before x264.
enum VideoEncoders {
    static func attempts(hevc: Bool, height: Int?, spec: String = ":v") -> [[String]] {
        let br = bitrate(height: height, hevc: hevc)
        var list: [[String]] = []
        if hevc {
            let tag = ["-tag\(spec)", "hvc1"]
            #if arch(arm64)
            list.append(["-c\(spec)", "hevc_videotoolbox", "-q\(spec)", "65"] + tag)
            #endif
            list.append(["-c\(spec)", "hevc_videotoolbox", "-b\(spec)", br] + tag)
        }
        #if arch(arm64)
        if !hevc { list.append(["-c\(spec)", "h264_videotoolbox", "-q\(spec)", "65", "-pix_fmt\(spec)", "yuv420p"]) }
        #endif
        // also the fallback for HEVC on Macs whose hardware has no HEVC encoder
        list.append(["-c\(spec)", "h264_videotoolbox", "-b\(spec)", bitrate(height: height, hevc: false), "-pix_fmt\(spec)", "yuv420p"])
        list.append(["-c\(spec)", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt\(spec)", "yuv420p"])
        return list
    }

    /// Generous bitrates (close to the source's own): a fixed-bitrate hardware encode should not look worse.
    static func bitrate(height: Int?, hevc: Bool) -> String {
        let h = height ?? 1080
        let mbps: Double = h >= 4000 ? 80 : h >= 2000 ? 40 : h >= 1400 ? 20 : h >= 1000 ? 10 : h >= 700 ? 6 : 3
        return "\(Int(mbps * (hevc ? 0.7 : 1)))M"
    }
}
