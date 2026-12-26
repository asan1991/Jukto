using System.Globalization;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Jukto.Services;

/// Everything Jukto asks yt-dlp: the same choices as the Mac app (Jukto/Services/YTDLPService.swift), minus the
/// QuickTime-only conversions, which Windows players don't need.
public static class YtDlp
{
    public static async Task<string?> VersionAsync()
    {
        var lines = new Lines();
        try { return await ProcessRunner.RunAsync(AppInfo.YtDlp, new[] { "--version" }, lines.Add) == 0 ? lines.All.FirstOrDefault() : null; }
        catch { return null; }
    }

    // MARK: analyze
    public static async Task<VideoMetadata> FetchMetadataAsync(string url, CancellationToken ct)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || (u.Scheme != "http" && u.Scheme != "https"))
            throw new JuktoException("Only http(s) links are supported.");
        var platform = PlatformInfo.Detect(url);

        // 0. YouTube: ask as the Vision Pro app only. It lists every size up to 8K, and unlike the usual set needs no
        //    JavaScript puzzle solved first, so the answer comes in half the time. It can't read a few kinds of video
        //    (age-restricted, for one): those go on to the normal way.
        if (platform == Platform.YouTube)
        {
            try { return await InfoAttempt(url, platform, Array.Empty<string>(), null, ct, "visionos"); }
            catch (JuktoException e) when (!IsFinalError(e.Message)) { }
            ct.ThrowIfCancellationRequested();
        }

        // 1. the normal way
        JuktoException first;
        try { return await InfoAttempt(url, platform, Array.Empty<string>(), null, ct); }
        catch (JuktoException e) { first = e; }
        ct.ThrowIfCancellationRequested();

        // 2. some sites only answer to a real browser: imitate Chrome's TLS fingerprint
        if (platform == Platform.Web)
        {
            try
            {
                var md = await InfoAttempt(url, platform, new[] { "--impersonate", "chrome" }, null, ct);
                md.Impersonate = true;
                return md;
            }
            catch (JuktoException) { }
            ct.ThrowIfCancellationRequested();
        }

        // 3. the site wants a sign-in: Firefox's (Chrome and Edge lock their cookies away from other apps on Windows)
        if (PlatformInfo.LooksLikeAuthError(first.Message) && FirefoxInstalled())
        {
            try
            {
                var md = await InfoAttempt(url, platform, Array.Empty<string>(), "firefox", ct);
                md.Browser = "firefox";
                return md;
            }
            catch (JuktoException) { }
        }
        if (PlatformInfo.LooksLikeAuthError(first.Message))
            throw new JuktoException(first.Message + "\n\nThis video needs a sign-in. Sign in to the site in Firefox, then try again: Jukto uses Firefox's sign-in.");
        throw first;
    }

    private static bool FirefoxInstalled()
    {
        var profiles = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Mozilla", "Firefox", "Profiles");
        return Directory.Exists(profiles);
    }

    /// yt-dlp's own choice of YouTube clients lists EVERY format, 8K included (android_vr, which used to be needed for
    /// that, is refused by YouTube since August 2026). No translated auto-captions: hundreds of them, slow to list.
    private static string[] YouTubeArgs(string clients = "default") =>
        new[] { "--extractor-args", $"youtube:player_client={clients};skip=translated_subs" };

    private static async Task<VideoMetadata> InfoAttempt(string url, Platform platform, string[] extra, string? browser, CancellationToken ct,
                                                         string clients = "default")
    {
        var args = new List<string> { "-J", "--no-playlist", "--skip-download", "--socket-timeout", "20" };
        args.AddRange(extra);
        if (platform == Platform.YouTube) args.AddRange(YouTubeArgs(clients));
        if (browser != null) { args.Add("--cookies-from-browser"); args.Add(browser); }
        args.Add("--"); args.Add(url);

        var outBuf = new StringBuilder();
        var err = new Lines();
        var code = await WarmYtDlp.RunAsync(args, WarmYtDlp.Role.Analyze, l => { lock (outBuf) outBuf.AppendLine(l); }, err.Add, ct: ct);
        ct.ThrowIfCancellationRequested();
        if (code != 0) throw new JuktoException(err.LastError ?? $"yt-dlp exited with code {code}");
        string? json;
        lock (outBuf) json = outBuf.ToString().Split('\n').LastOrDefault(l => l.TrimStart().StartsWith("{"));
        if (json == null) throw new JuktoException("Couldn't read video information.");
        return Parse(Encoding.UTF8.GetBytes(json.Trim()), url, platform);
    }

    public static VideoMetadata Parse(byte[] data, string url, Platform platform)
    {
        var root = JsonNode.Parse(data) as JsonObject ?? throw new JuktoException("Couldn't read video information.");
        var entries = root["entries"] as JsonArray;
        var src = entries?.OfType<JsonObject>().FirstOrDefault() ?? root;
        var formats = src["formats"] as JsonArray;
        var duration = Dbl(src["duration"]) ?? Dbl(root["duration"]);
        var offer = new MediaOffer(formats, duration);
        var md = new VideoMetadata
        {
            Title = Str(src["title"]) ?? Str(root["title"]) ?? "Untitled",
            Uploader = Str(src["uploader"]) ?? Str(src["channel"]) ?? Str(root["uploader"]),
            Duration = duration,
            Thumbnail = Str(src["thumbnail"]) ?? Str(root["thumbnail"]),
            Platform = platform,
            OriginalUrl = url,
            DownloadUrl = url,
            MaxHeight = offer.Choices.FirstOrDefault()?.Size,
            Offer = offer,
            AudioLanguages = formats?.OfType<JsonObject>().Where(f => Str(f["vcodec"]) == "none").Select(f => Str(f["language"]) ?? "")
                                     .Where(l => l.Length > 0).Distinct().OrderBy(l => l, StringComparer.Ordinal).ToList() ?? new(),
        };
        if (entries == null && formats is { Count: > 0 }) md.Info = data;

        // subtitles: the site's own tracks, plus the auto captions in the video's own language only
        var tracks = new List<SubtitleTrack>();
        if (src["subtitles"] is JsonObject subs)
            foreach (var (code, v) in subs)
                if (code != "live_chat") tracks.Add(new SubtitleTrack(code, TrackName(code, v), false));
        tracks.Sort((a, b) => string.Compare(a.Name, b.Name, StringComparison.CurrentCultureIgnoreCase));
        var lang = Str(src["language"])?.ToLowerInvariant();
        if (src["automatic_captions"] is JsonObject auto)
            foreach (var (code, v) in auto)
                if (code.EndsWith("-orig") || (lang != null && code.ToLowerInvariant() == lang))
                    tracks.Add(new SubtitleTrack(code, TrackName(code, v) + " (auto)", true));
        md.SubtitleTracks = tracks.Take(60).ToList();
        return md;
    }

    private static string TrackName(string code, JsonNode? v)
    {
        var n = (v as JsonArray)?.OfType<JsonObject>().Select(o => Str(o["name"])).FirstOrDefault(s => !string.IsNullOrEmpty(s));
        if (n != null) return n;
        try { return CultureInfo.GetCultureInfo(code.Replace("-orig", "")).DisplayName; } catch { return code; }
    }

    private static string? Str(JsonNode? n) { try { return n?.GetValue<string>(); } catch { return null; } }
    private static double? Dbl(JsonNode? n) { try { return n?.GetValue<double>(); } catch { return null; } }

    // MARK: download
    public static string MakeStamp() => DateTime.Now.ToString("HH-mm-ss_dd-MM-yyyy", CultureInfo.InvariantCulture);

    public static string TempFolder(string dir) => Path.Combine(dir, ".Jukto partial downloads");

    public static async Task<string> DownloadAsync(VideoMetadata m, DownloadOptions o, string directory, string stamp,
                                                    ProcessHandle handle, Action<ProgressUpdate> onProgress)
    {
        Directory.CreateDirectory(directory);
        var args = new List<string>
        {
            "--no-playlist", "--newline", "--progress", "--no-mtime",
            "--buffer-size", "1M", "--progress-delta", "0.25",
            "--retries", "10", "--fragment-retries", "10", "--socket-timeout", "20",
            "--progress-template",
            "download:CLIPPROG %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s",
            "--print", "after_move:CLIPPATH %(filepath)s",
            "--ffmpeg-location", AppInfo.BundledBin,
            "-P", directory,
            "--windows-filenames",
        };
        // Pieces and .part files go to a hidden folder next to the download: the save folder shows just the result.
        var temp = TempFolder(directory);
        try
        {
            var di = Directory.CreateDirectory(temp);
            di.Attributes |= FileAttributes.Hidden;
            args.Add("-P"); args.Add("temp:" + temp);
        }
        catch { }
        args.Add("-o"); args.Add(OutputTemplate(m, stamp));
        args.AddRange(FormatArgs(o, m.Platform));
        if (m.Platform == Platform.YouTube) { args.Add("--http-chunk-size"); args.Add("10M"); }
        // Trimming: the whole video is fetched with yt-dlp's fast downloader and cut here when that is quicker
        // (short videos, or a big part of one); otherwise ffmpeg streams just the section.
        var localCut = UsesLocalCut(m, o);
        var sectionCut = o.HasClip && !localCut && !o.ExtrasOnly;
        if (sectionCut)
        {
            var a = o.ClipStart ?? 0;
            var b = o.ClipEnd is { } e ? e.ToString("0.00", CultureInfo.InvariantCulture) : "inf";
            args.Add("--download-sections"); args.Add($"*{a.ToString("0.00", CultureInfo.InvariantCulture)}-{b}");
            args.Add("--downloader-args"); args.Add("ffmpeg_i:-multiple_requests 1 -probesize 5M -analyzeduration 3M -reconnect 1 -reconnect_streamed 1");
        }
        if (m.Browser != null) { args.Add("--cookies-from-browser"); args.Add(m.Browser); }
        if (m.Sniffed && m.Referer != null) { args.Add("--referer"); args.Add(m.Referer); }
        if (m.Impersonate) { args.Add("--impersonate"); args.Add("chrome"); }

        double? totalLen = sectionCut ? (o.ClipEnd ?? m.Duration ?? 0) - (o.ClipStart ?? 0) : m.Duration;
        var threads = Settings.Current.Threads;
        var pieces = m.Platform == Platform.YouTube && !sectionCut;

        async Task<(int code, string? path, Lines errors)> Attempt(List<string> tail, int n, bool bailOnRefusal)
        {
            string? path = null;
            var errors = new Lines();
            var bailed = false;
            var meter = new SpeedMeter();
            var last = DateTime.MinValue;
            bool Emit(bool force) { var now = DateTime.UtcNow; if (!force && (now - last).TotalMilliseconds < 250) return false; last = now; return true; }
            var all = new List<string>(args) { "-N", n.ToString() };
            all.AddRange(tail);
            var code = await WarmYtDlp.RunAsync(all, WarmYtDlp.Role.Download, line =>
            {
                line = line.Trim();
                if (line.StartsWith("CLIPPATH ")) path = line["CLIPPATH ".Length..];
                else if (line.StartsWith("CLIPPROG ") && ParseProgress(line, meter) is { } u && Emit((u.Fraction ?? 0) >= 0.99)) onProgress(u);
            }, line =>
            {
                if (FfmpegSeconds(line) is { } t)
                {
                    if (!Emit(false)) return;
                    var bytes = FfmpegBytes(line);
                    var sp = bytes is { } bb ? meter.Update(bb) : null;
                    double? frac = totalLen is > 0 ? Math.Min(0.95, t / totalLen.Value) : null;
                    onProgress(new ProgressUpdate(frac, sp is { } s ? Format.Bytes(s) + "/s" : "", "", bytes is { } x ? Format.Bytes(x) : ""));
                }
                else
                {
                    errors.Add(line);
                    if (bailOnRefusal && !bailed && IsThrottled(line)) { bailed = true; handle.StopCurrent(); }
                }
            }, handle);
            return (code, path, errors);
        }

        var plain = new List<string> { "--", m.DownloadUrl };
        var plans = new List<(List<string> tail, bool pieces)>();
        var infoFiles = new List<string>();
        try
        {
            // Reuse the analysis: no second extraction (the long pause before every download).
            if (m.Info != null)
            {
                if (pieces && SplitIntoPieces(m.Info) is { } split)
                {
                    var f = WritePrivate(split, "info-pieces"); infoFiles.Add(f);
                    plans.Add((new List<string> { "--load-info-json", f }, true));
                }
                var g = WritePrivate(m.Info, "info"); infoFiles.Add(g);
                plans.Add((new List<string> { "--load-info-json", g }, false));
            }
            var anyFormat = new List<string> { "-f", "bv*+ba/b", "--merge-output-format", o.Format == OutputFormat.Webm ? "webm" : "mp4" };
            if (o.Format == OutputFormat.Mov) anyFormat.AddRange(new[] { "--remux-video", "mov" });
            // Subtitles / cover only: yt-dlp downloads no media, so it reports no file: find what it wrote.
            string? WrittenFile()
            {
                var mark = $"_Jukto_{stamp}.";
                var mine = Directory.EnumerateFiles(directory).Where(f => Path.GetFileName(f).Contains(mark) && !f.EndsWith(".part") && !f.EndsWith(".ytdl")).ToList();
                return mine.FirstOrDefault(f => f.EndsWith(".srt") || f.EndsWith(".vtt")) ?? mine.FirstOrDefault();
            }
            if (m.Platform == Platform.YouTube)
            {
                plans.Add((YouTubeArgs().Concat(plain).ToList(), false));
                plans.Add((YouTubeArgs("web_embedded,android_vr").Concat(plain).ToList(), false));
                if (!o.IsAudio && !o.ExtrasOnly) plans.Add((YouTubeArgs().Concat(anyFormat).Concat(plain).ToList(), false));
            }
            else
            {
                plans.Add((plain, false));
                if (!o.IsAudio && !o.ExtrasOnly) plans.Add((anyFormat.Concat(plain).ToList(), false));
            }

            (int code, string? path, Lines errors) result = (1, null, new Lines());
            foreach (var plan in plans)
            {
                result = await Attempt(plan.tail, threads, plan.pieces);
                if (handle.IsCancelled) break;
                if (o.FilesOnly && result.code == 0) { result.path = WrittenFile(); break; }
                if (result.code == 0 && result.path != null && File.Exists(result.path)) break;
                var text = result.errors.Joined;
                if (PlatformInfo.LooksLikeAuthError(text) || IsFinalError(text)) break;
                if (IsThrottled(text)) threads = Math.Min(threads, 4);
            }

            if (handle.IsCancelled) { RemoveLeftovers(temp, stamp); throw new OperationCanceledException(); }
            if (result.code == 0) RemoveLeftovers(temp, stamp);
            if (o.FilesOnly && result.code == 0 && result.path == null)
                throw new JuktoException("Nothing was saved: this video has no subtitles or cover in the chosen form.");
            if (result.code != 0 || result.path == null || !File.Exists(result.path))
                throw new JuktoException(result.errors.LastError ?? $"yt-dlp exited with code {result.code}");
            var file = result.path;
            if (localCut)
            {
                onProgress(new ProgressUpdate(0, "", "", "", "Trimming"));
                file = await Ffmpeg.CutAsync(file, o.ClipStart ?? 0, o.ClipEnd, o.Format, handle,
                                             f => onProgress(new ProgressUpdate(f, "", "", "", "Trimming")));
            }
            if (o.TargetSizeMb is > 0 and var mb && !o.ExtrasOnly)
            {
                var phase = $"Compressing to {mb} MB";
                onProgress(new ProgressUpdate(0, "", "", "", phase));
                file = await Ffmpeg.CompressAsync(file, o.Format, mb, handle, f => onProgress(new ProgressUpdate(f, "", "", "", phase)));
            }
            return file;
        }
        finally
        {
            foreach (var f in infoFiles) { try { File.Delete(f); } catch { } }
        }
    }

    /// Same rule as the Mac app (YTDLPService.usesLocalCut): fetch the whole video and cut it here when the clip is
    /// at least half of it, or the video is short enough that downloading all of it is quicker than ffmpeg
    /// reading just the section over one slow connection. Streams sniffed from a page are always cut by ffmpeg.
    public static bool UsesLocalCut(VideoMetadata m, DownloadOptions o)
    {
        if (!o.HasClip || o.ExtrasOnly || m.Duration is not > 0 || m.Sniffed) return false;
        var d = m.Duration.Value;
        var share = ((o.ClipEnd ?? d) - (o.ClipStart ?? 0)) / d;
        var tall = (o.Height ?? m.MaxHeight ?? 1080) > 1080;
        double limit = o.IsAudio ? 3600 : tall ? 240 : 900;
        return share >= 0.5 || d <= limit;
    }

    private static string WritePrivate(byte[] data, string name)
    {
        var f = Path.Combine(AppInfo.TempDir, $"{name}-{Guid.NewGuid():N}.json");
        File.WriteAllBytes(f, data);
        return f;
    }

    public static void RemoveLeftovers(string folder, string stamp)
    {
        try
        {
            var mark = $"_Jukto_{stamp}.";
            foreach (var f in Directory.EnumerateFileSystemEntries(folder).Where(f => Path.GetFileName(f).Contains(mark)).ToList())
            {
                try { if (Directory.Exists(f)) Directory.Delete(f, true); else File.Delete(f); } catch { }
            }
            if (!Directory.EnumerateFileSystemEntries(folder).Any()) Directory.Delete(folder);
        }
        catch { }
    }

    /// On launch: pieces of downloads that will never continue (older than 3 days) are deleted.
    public static void RemoveStaleLeftovers(string dir)
    {
        try
        {
            var folder = TempFolder(dir);
            if (!Directory.Exists(folder)) return;
            foreach (var f in Directory.EnumerateFileSystemEntries(folder).ToList())
            {
                if (File.GetLastWriteTime(f) < DateTime.Now.AddDays(-3))
                    try { if (Directory.Exists(f)) Directory.Delete(f, true); else File.Delete(f); } catch { }
            }
            if (!Directory.EnumerateFileSystemEntries(folder).Any()) Directory.Delete(folder);
        }
        catch { }
    }

    /// On launch, before the first yt-dlp starts: what an earlier Jukto left in its temporary folder (it can't still
    /// be in use, as only one Jukto runs at a time). The unpacked tools are big, so those go in the background.
    public static void ClearTemp()
    {
        try
        {
            foreach (var f in Directory.GetFiles(AppInfo.TempDir)) try { File.Delete(f); } catch { }
            var old = Directory.GetDirectories(AppInfo.RunDir);
            if (old.Length > 0) _ = Task.Run(() => { foreach (var d in old) try { Directory.Delete(d, true); } catch { } });
        }
        catch { }
    }

    public static bool IsThrottled(string text)
    {
        var l = text.ToLowerInvariant();
        return l.Contains("http error 403") || l.Contains("http error 429") || l.Contains("too many requests");
    }

    private static readonly string[] FinalMarkers =
    {
        "unsupported url", "video unavailable", "has been removed", "is not available in your country",
        "no space left on device", "permission denied", "read-only file system", "drm", "http error 404",
        "http error 410", "this live event will begin", "premieres in", "is offline", "there is not enough space",
    };
    public static bool IsFinalError(string text) { var l = text.ToLowerInvariant(); return FinalMarkers.Any(l.Contains); }

    /// YouTube's single-file streams as 10 MB `&range=` pieces (what yt-dlp's formats=dashy does), so -N applies.
    public static byte[]? SplitIntoPieces(byte[] data, long pieceSize = 10 << 20)
    {
        try
        {
            if (JsonNode.Parse(data) is not JsonObject info || info["formats"] is not JsonArray formats) return null;
            var changed = false;
            foreach (var f in formats.OfType<JsonObject>())
            {
                var proto = Str(f["protocol"]);
                var url = Str(f["url"]);
                if ((proto != "https" && proto != "http") || url == null || !url.Contains("googlevideo.com") || !url.Contains('?')
                    || url.Contains("&range=") || url.Contains("?range=") || f.ContainsKey("is_from_start")) continue;
                long size;
                try { size = (long)(f["filesize"]?.GetValue<double>() ?? 0); } catch { continue; }
                if (size <= pieceSize) continue;
                var arr = new JsonArray();
                for (long s = 0; s < size; s += pieceSize)
                    arr.Add(new JsonObject { ["url"] = $"{url}&range={s}-{Math.Min(s + pieceSize - 1, size - 1)}" });
                f["protocol"] = "http_dash_segments";
                f["fragments"] = arr;
                f.Remove("downloader_options");
                changed = true;
            }
            if (!changed) return null;
            info.Remove("requested_formats");
            return Encoding.UTF8.GetBytes(info.ToJsonString());
        }
        catch { return null; }
    }

    /// [OriginalName]_Jukto_HH-mm-ss_DD-MM-YYYY
    private static string OutputTemplate(VideoMetadata m, string stamp)
    {
        var suffix = $"_Jukto_{stamp}";
        if (m.Platform == Platform.Reddit || m.Sniffed)
        {
            var safe = Format.SanitizeFileName(m.Title).Replace("%", "%%");
            return $"{(safe.Length == 0 ? "video" : safe)}{suffix}.%(ext)s";
        }
        return $"%(title).100B{suffix}.%(ext)s";
    }

    private static string? SafeCode(string s)
    {
        var c = new string(s.Where(ch => char.IsLetterOrDigit(ch) || ch == '-' || ch == '_').ToArray());
        return c.Length == 0 ? null : c;
    }

    public static List<string> FormatArgs(DownloadOptions o, Platform platform)
    {
        // yt-dlp's "res" is the shorter side of the picture, so a vertical 1080 × 1920 video counts as 1080.
        var res = o.Height is { } h ? $"res:{h}" : "res";
        var lang = o.AudioTrack is { } at && at != "*" ? SafeCode(at) : null;
        var allAudio = o.AudioTrack == "*" && !o.IsAudio;
        var sound = lang != null ? $"ba[language^={lang}]/ba/b" : "ba/b";
        var args = new List<string>();

        void Subtitles(bool embed)
        {
            if (o.Subtitles == SubtitleMode.Off || o.SubtitleTrack is not { } t || SafeCode(t.Code) is not { } code) return;
            args.Add("--write-subs");
            if (t.IsAuto) args.Add("--write-auto-subs");
            args.Add("--sub-langs"); args.Add(code);
            if (embed) args.AddRange(new[] { "--embed-subs", "--sub-format", "srt/vtt/best" });
            else args.AddRange(new[] { "--convert-subs", o.Subtitles == SubtitleMode.Vtt ? "vtt" : "srt" });
        }

        if (o.ExtrasOnly)
        {
            // No video: the original sound track as it is (nothing converted), or subtitle and cover files.
            if (o.FilesOnly) { args.Add("--skip-download"); Subtitles(embed: false); }
            else { args.Add("-f"); args.Add(sound); }
            if (o.Cover != CoverMode.Off) args.AddRange(new[] { "--write-thumbnail", "--convert-thumbnails", "jpg" });
            return args;
        }
        if (o.Format == OutputFormat.Mp3)
        {
            args.AddRange(new[] { "-f", sound, "-x", "--audio-format", "mp3", "--audio-quality", "0" });
        }
        else
        {
            var ext = o.Format == OutputFormat.Webm ? "webm" : "mp4";
            // A ready-made single stream at exactly that height, else the best video + audio merged losslessly.
            var single = o.Height is { } hh && lang == null && !allAudio ? $"b[height={hh}][ext={ext}]/" : "";
            var sel = single + (allAudio ? "bv*+mergeall[vcodec=none]/bv*+ba/b" : lang != null ? $"bv*+ba[language^={lang}]/bv*+ba/b" : "bv*+ba/b");
            // H.264 + AAC first at the same height: plays everywhere on Windows without extra codecs.
            // (HEVC needs a paid Store extension on Windows, so it is never preferred.)
            var sort = o.Format switch
            {
                OutputFormat.Webm => $"{res},fps,vcodec:vp9,acodec:opus",
                OutputFormat.Mov => $"vcodec:h264,{res},fps,acodec:aac",
                _ => platform == Platform.Instagram ? $"vcodec:h264,{res},fps,acodec:aac" : $"{res},fps,vcodec:h264,acodec:aac",
            };
            args.AddRange(new[] { "-f", sel, "-S", sort, "--merge-output-format", ext });
            if (o.Format == OutputFormat.Mov) args.AddRange(new[] { "--remux-video", "mov" });
            if (allAudio) args.Add("--audio-multistreams");
            Subtitles(embed: o.Subtitles == SubtitleMode.Embed && o.Format != OutputFormat.Mov);
        }
        switch (o.Cover)
        {
            case CoverMode.File: args.AddRange(new[] { "--write-thumbnail", "--convert-thumbnails", "jpg" }); break;
            case CoverMode.Embed:
                if (o.Format == OutputFormat.Webm) args.AddRange(new[] { "--write-thumbnail", "--convert-thumbnails", "jpg" });
                else args.AddRange(new[] { "--embed-thumbnail", "--convert-thumbnails", "jpg" });
                break;
        }
        return args;
    }

    private static double? FfmpegSeconds(string line)
    {
        var i = line.IndexOf("time=", StringComparison.Ordinal);
        if (i < 0) return null;
        var tok = new string(line[(i + 5)..].TakeWhile(c => !char.IsWhiteSpace(c)).ToArray()).Split(':');
        if (tok.Length != 3) return null;
        if (!double.TryParse(tok[0], NumberStyles.Float, CultureInfo.InvariantCulture, out var h) || h < 0 ||
            !double.TryParse(tok[1], NumberStyles.Float, CultureInfo.InvariantCulture, out var m) ||
            !double.TryParse(tok[2], NumberStyles.Float, CultureInfo.InvariantCulture, out var s)) return null;
        return h * 3600 + m * 60 + s;
    }

    private static double? FfmpegBytes(string line)
    {
        var i = line.IndexOf("size=", StringComparison.Ordinal);
        if (i < 0) return null;
        var tok = new string(line[(i + 5)..].TrimStart().TakeWhile(c => !char.IsWhiteSpace(c)).ToArray());
        var digits = new string(tok.TakeWhile(char.IsDigit).ToArray());
        if (!double.TryParse(digits, NumberStyles.Float, CultureInfo.InvariantCulture, out var n)) return null;
        var unit = tok[digits.Length..].ToLowerInvariant();
        return unit.StartsWith("k") ? n * 1024 : unit.StartsWith("m") ? n * 1_048_576 : unit.StartsWith("g") ? n * 1_073_741_824 : n;
    }

    private static ProgressUpdate? ParseProgress(string line, SpeedMeter meter)
    {
        var p = line.Split(' ');
        if (p.Length < 6) return null;
        double? D(string s) => double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var v) ? v : null;
        var downloaded = D(p[1]);
        var total = D(p[2]) ?? D(p[3]);
        var speed = D(p[4]);
        if (speed == null && downloaded is { } d0) speed = meter.Update(d0);
        var eta = D(p[5]);
        if (eta == null && total is { } t && downloaded is { } d && speed is > 0 && t > d) eta = (t - d) / speed.Value;
        double? frac = downloaded is { } dd && total is > 0 ? Math.Min(0.99, dd / total.Value) : null;
        return new ProgressUpdate(frac, speed is { } s ? Format.Bytes(s) + "/s" : "", eta is { } e ? Format.Timecode(e) : "",
                                  downloaded is { } x ? Format.Bytes(x) : "");
    }

    private sealed class SpeedMeter
    {
        private double _lastBytes; private DateTime _lastAt = DateTime.MinValue; private double? _speed;
        public double? Update(double bytes)
        {
            var now = DateTime.UtcNow;
            if (_lastAt != DateTime.MinValue)
            {
                var dt = (now - _lastAt).TotalSeconds;
                if (dt >= 0.5 && bytes >= _lastBytes)
                {
                    var inst = (bytes - _lastBytes) / dt;
                    _speed = _speed is { } s ? s * 0.6 + inst * 0.4 : inst;
                    _lastBytes = bytes; _lastAt = now;
                }
                return _speed;
            }
            _lastBytes = bytes; _lastAt = now;
            return null;
        }
    }
}
