using System.Globalization;
using System.IO;
using System.Text.Json.Nodes;

namespace Jukto.Services;

/// ffmpeg / ffprobe work done after yt-dlp: cutting a trimmed clip out of a fully downloaded video
/// (the same as FFmpegService.cutPrecisely in the Mac app).
public static class Ffmpeg
{
    public sealed record Probe(double? Duration, string? VideoCodec, string? AudioCodec, int? Height);

    public static async Task<Probe?> ProbeAsync(string file)
    {
        var outBuf = new Lines();
        try
        {
            var code = await ProcessRunner.RunAsync(AppInfo.Tool("ffprobe"),
                new[] { "-v", "error", "-print_format", "json", "-show_format", "-show_streams", file }, outBuf.Add);
            if (code != 0) return null;
            if (JsonNode.Parse(string.Join("\n", outBuf.All)) is not JsonObject root) return null;
            string? v = null, a = null; int? h = null;
            foreach (var s in (root["streams"] as JsonArray)?.OfType<JsonObject>() ?? Enumerable.Empty<JsonObject>())
            {
                var type = (string?)s["codec_type"];
                var disposition = s["disposition"] as JsonObject;
                var cover = disposition?["attached_pic"]?.GetValue<int>() == 1;
                if (type == "video" && v == null && !cover) { v = (string?)s["codec_name"]; h = (int?)s["height"]?.GetValue<double>(); }
                else if (type == "audio" && a == null) a = (string?)s["codec_name"];
            }
            double? dur = double.TryParse((string?)root["format"]?["duration"], NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : null;
            return new Probe(dur, v, a, h);
        }
        catch { return null; }
    }

    /// Video encoders, fastest first: the graphics card's own (NVIDIA, Intel, AMD; a missing one fails at once),
    /// then x264 in software.
    private static List<string[]> EncodeAttempts() => new()
    {
        new[] { "-c:v", "h264_nvenc", "-preset", "p4", "-cq", "21", "-pix_fmt", "yuv420p" },
        new[] { "-c:v", "h264_qsv", "-global_quality", "21", "-pix_fmt", "nv12" },
        new[] { "-c:v", "h264_amf", "-quality", "balanced", "-rc", "cqp", "-qp_i", "20", "-qp_p", "22", "-pix_fmt", "yuv420p" },
        new[] { "-c:v", "libx264", "-preset", "veryfast", "-crf", "20", "-pix_fmt", "yuv420p" },
    };

    /// Sound an MP4 can hold as it is is copied; anything else becomes AAC.
    private static string[] AudioArgs(Probe p) => p.AudioCodec == null ? Array.Empty<string>()
        : new[] { "aac", "mp3", "ac3", "eac3", "alac" }.Contains(p.AudioCodec) ? new[] { "-c:a", "copy" } : new[] { "-c:a", "aac", "-b:a", "192k" };

    /// Cuts start…end out of a downloaded file, frame-exactly, in one pass (seek, then encode only the clip).
    /// WebM and MP3 are cut by stream copy. Replaces the file; returns its path.
    public static async Task<string> CutAsync(string input, double start, double? end, OutputFormat format,
                                              ProcessHandle handle, Action<double> onProgress)
    {
        var p = await ProbeAsync(input);
        var full = p?.Duration;
        var stop = end ?? full ?? 0;
        var len = stop - start;
        if (len <= 0) return input;
        if (full is { } d && d <= len + 1) return input;   // already this long (e.g. a site that only sent the part)
        var ext = Path.GetExtension(input).TrimStart('.').ToLowerInvariant();
        var isMp4 = ext is "mp4" or "m4v" or "mov";
        var attempts = new List<(string[] v, string[] a)>();
        if (p != null && p.VideoCodec != null && isMp4 && format is OutputFormat.Mp4 or OutputFormat.Mov)
            attempts.AddRange(EncodeAttempts().Select(v => (v, AudioArgs(p))));
        attempts.Add((new[] { "-c", "copy" }, Array.Empty<string>()));   // last resort: cut at the nearest keyframe
        var ss = Math.Max(0, start).ToString("0.000", CultureInfo.InvariantCulture);
        var t = len.ToString("0.000", CultureInfo.InvariantCulture);
        var errors = new Lines();
        foreach (var (v, a) in attempts)
        {
            var tmp = Path.Combine(Path.GetDirectoryName(input)!, $".jukto-{Guid.NewGuid():N}.{ext}");
            var args = new List<string> { "-hide_banner", "-y", "-ss", ss, "-i", input, "-t", t, "-map", "0:v:0?", "-map", "0:a?", "-map_metadata", "0" };
            args.AddRange(v); args.AddRange(a);
            // (no -avoid_negative_ts make_zero: with the seek before -i and the sound copied, it shifted the picture and
            // kept the sound from 0:00, so the clip came out as long as its END time)
            if (isMp4) args.AddRange(new[] { "-movflags", "+faststart" });
            args.AddRange(new[] { "-progress", "pipe:1", "-nostats", tmp });
            var code = await ProcessRunner.RunAsync(AppInfo.FFmpeg, args, line =>
            {
                if (line.StartsWith("out_time_us=") && double.TryParse(line[12..], NumberStyles.Float, CultureInfo.InvariantCulture, out var us))
                    onProgress(Math.Clamp(us / 1_000_000 / len, 0, 0.99));
            }, errors.Add, handle, lowPriority: true);
            if (handle.IsCancelled) { TryDelete(tmp); throw new OperationCanceledException(); }
            if (code == 0 && File.Exists(tmp) && new FileInfo(tmp).Length > 0)
            {
                File.Move(tmp, input, overwrite: true);
                return input;
            }
            TryDelete(tmp);
        }
        throw new JuktoException("Couldn't trim the video: " + (errors.LastError ?? "ffmpeg failed"));
    }

    /// Makes the file fit into `targetMb` megabytes (the same as FFmpegService.compress in the Mac app). A file that
    /// fits already is left alone.
    public static async Task<string> CompressAsync(string input, OutputFormat format, int targetMb, ProcessHandle handle, Action<double> onProgress)
    {
        var target = targetMb * 1_048_576.0;
        if (new FileInfo(input).Length <= target) return input;
        var length = (await ProbeAsync(input))?.Duration ?? 0;
        if (length <= 0) return input;
        var total = target * 8 * 0.93 / length;                 // 7% for the container
        var v = (long)Math.Max(100_000, total - 128_000);
        string N(double d) => ((long)d).ToString(CultureInfo.InvariantCulture);
        var tmp = Path.Combine(Path.GetDirectoryName(input)!, $".jukto-{Guid.NewGuid():N}{Path.GetExtension(input)}");
        var args = new List<string> { "-hide_banner", "-y", "-i", input, "-progress", "pipe:1", "-nostats" };
        args.AddRange(format switch
        {
            OutputFormat.Mp3 => new[] { "-vn", "-c:a", "libmp3lame", "-b:a", N(Math.Clamp(total / 1000, 32, 320)) + "k" },
            OutputFormat.Webm => new[] { "-c:v", "libvpx-vp9", "-b:v", N(v), "-deadline", "good", "-cpu-used", "4", "-c:a", "libopus", "-b:a", "128k" },
            _ => new[] { "-c:v", "libx264", "-preset", "medium", "-b:v", N(v), "-maxrate", N(v * 1.5), "-bufsize", N(v * 2),
                         "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart" },
        });
        args.Add(tmp);
        var errors = new Lines();
        var code = await ProcessRunner.RunAsync(AppInfo.FFmpeg, args, line =>
        {
            if (line.StartsWith("out_time_us=") && double.TryParse(line[12..], NumberStyles.Float, CultureInfo.InvariantCulture, out var us))
                onProgress(Math.Clamp(us / 1_000_000 / length, 0, 0.99));
        }, errors.Add, handle, lowPriority: true);
        if (handle.IsCancelled) { TryDelete(tmp); throw new OperationCanceledException(); }
        if (code != 0) { TryDelete(tmp); throw new JuktoException("Couldn't compress the file: " + (errors.LastError ?? $"ffmpeg exited with code {code}")); }
        File.Move(tmp, input, overwrite: true);
        return input;
    }

    private static void TryDelete(string f) { try { File.Delete(f); } catch { } }
}
