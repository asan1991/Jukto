using System.Globalization;
using System.IO;

namespace Jukto.Services;

/// `Jukto.exe --test-download <url> <folder> <start> <end> [--duration <s>] [--sections]` (used by CI):
/// reads the link, downloads the part start…end exactly as the app does (fetch whole + cut here, or with
/// --sections let ffmpeg stream only that part), and checks the saved file's length. Writes test-download.txt.
public static class SelfTest
{
    /// `Jukto.exe --test-options <page> <folder>` (used by CI): saves one video in every other way the window offers and
    /// checks what came out. The page must hold a video with sound, a cover and subtitles. Writes test-options.txt.
    public static async Task<int> OptionsAsync(string[] args)
    {
        var url = args[1]; var dir = args[2];
        var report = new List<string>();
        var failed = 0;
        Directory.CreateDirectory(dir);
        try
        {
            var md = await YtDlp.FetchMetadataAsync(url, CancellationToken.None);
            var track = md.PreferredSubtitles;
            report.Add($"title={md.Title}, cover={md.Thumbnail != null}, subtitles={track?.Code ?? "none"}");

            async Task Try(string name, DownloadOptions o, Func<string, Ffmpeg.Probe?, string?> problem)
            {
                try
                {
                    var stamp = YtDlp.MakeStamp();
                    var path = await YtDlp.DownloadAsync(md, o, dir, stamp, new ProcessHandle(), _ => { });
                    var p = await Ffmpeg.ProbeAsync(path);
                    var all = Directory.GetFiles(dir, $"*_Jukto_{stamp}.*").Select(Path.GetExtension).OrderBy(e => e);
                    var bad = problem(path, p);
                    if (bad != null) failed++;
                    report.Add($"{(bad == null ? "OK  " : "FAIL")} {name}: {string.Join(" ", all)}, {new FileInfo(path).Length / 1048576.0:0.00} MB, " +
                               $"{p?.Duration ?? 0:0.0} s, {p?.VideoCodec ?? "no picture"}, {p?.AudioCodec ?? "no sound"}{(bad == null ? "" : ": " + bad)}");
                }
                catch (Exception e) { failed++; report.Add($"FAIL {name}: {e.Message}"); }
                await Task.Delay(1100);     // the time in the file name is what tells downloads apart
            }
            static double Mb(string f) => new FileInfo(f).Length / 1048576.0;
            static string? Need(bool ok, string otherwise) => ok ? null : otherwise;

            await Try("size limit 2 MB", new() { TargetSizeMb = 2 },
                (f, p) => Need(Mb(f) <= 2.1, "too big") ?? Need(p?.VideoCodec != null && p.AudioCodec != null, "picture or sound missing"));
            await Try("trimmed, size limit 1 MB", new() { ClipStart = 5, ClipEnd = 15, TargetSizeMb = 1 },
                (f, p) => Need(Mb(f) <= 1.05, "too big") ?? Need(Math.Abs((p?.Duration ?? 0) - 10) <= 1.5, "wrong length"));
            await Try("MP3", new() { Format = OutputFormat.Mp3, Kind = SaveKind.Audio },
                (f, p) => Need(f.EndsWith(".mp3") && p?.AudioCodec == "mp3", "not an MP3"));
            await Try("original sound", new() { Format = OutputFormat.Mp3, Kind = SaveKind.Audio, Original = true },
                (f, p) => Need(f.EndsWith(".m4a") && p?.AudioCodec == "aac", "not the site's own sound") ?? Need(p?.VideoCodec == null, "has a picture"));
            await Try("cover only", new() { Kind = SaveKind.Extras, Cover = CoverMode.File }, (f, _) => Need(f.EndsWith(".jpg"), "no JPG"));
            foreach (var (mode, ext) in new[] { (SubtitleMode.Srt, ".srt"), (SubtitleMode.Vtt, ".vtt") })
                await Try($"subtitles only ({ext})", new() { Kind = SaveKind.Extras, Subtitles = mode, SubtitleTrack = track },
                    (f, _) => Need(f.EndsWith(ext) && File.ReadAllText(f).Contains("-->"), "no subtitle file"));
            await Try("video with subtitles and cover inside", new() { Subtitles = SubtitleMode.Embed, SubtitleTrack = track, Cover = CoverMode.Embed },
                (f, p) => Need(p?.VideoCodec != null && p.AudioCodec != null, "picture or sound missing")
                          ?? Need(Directory.GetFiles(dir, Path.GetFileNameWithoutExtension(f) + ".*").Length == 1, "left a file beside the video"));
        }
        catch (Exception e) { failed++; report.Add("FAIL " + e.Message); }
        finally
        {
            WarmYtDlp.Close();
            report.Add(failed == 0 ? "RESULT: OK" : $"RESULT: {failed} FAILED");
            File.WriteAllLines(Path.Combine(dir, "test-options.txt"), report);
        }
        return failed == 0 ? 0 : 2;
    }

    public static async Task<int> DownloadAsync(string[] args)
    {
        string Arg(int i) => i < args.Length ? args[i] : throw new ArgumentException("usage: --test-download <url> <folder> <start> <end>");
        var url = Arg(1); var dir = Arg(2);
        var start = double.Parse(Arg(3), CultureInfo.InvariantCulture);
        var end = double.Parse(Arg(4), CultureInfo.InvariantCulture);
        var report = new List<string>();
        Directory.CreateDirectory(dir);
        try
        {
            var t1 = DateTime.UtcNow;
            var md = await YtDlp.FetchMetadataAsync(url, CancellationToken.None);
            var cold = (DateTime.UtcNow - t1).TotalSeconds;
            WarmYtDlp.Open();
            WarmYtDlp.Prepare(WarmYtDlp.Role.Analyze);
            await Task.Delay(5000);
            t1 = DateTime.UtcNow;
            md = await YtDlp.FetchMetadataAsync(url, CancellationToken.None);
            report.Add($"page read in {cold:0.00} s, with yt-dlp kept ready in {(DateTime.UtcNow - t1).TotalSeconds:0.00} s");
            await Task.Delay(3000);      // the next one gets ready for the download
            var di = Array.IndexOf(args, "--duration");
            if (di > 0 && di + 1 < args.Length) md.Duration = double.Parse(args[di + 1], CultureInfo.InvariantCulture);
            if (Array.IndexOf(args, "--sections") > 0) md.Duration = null;     // unknown length: ffmpeg cuts while downloading
            var o = new DownloadOptions { ClipStart = start, ClipEnd = end };
            report.Add($"title={md.Title}");
            report.Add($"way={(YtDlp.UsesLocalCut(md, o) ? "whole video, cut by Jukto" : "only the part, cut by ffmpeg while downloading")}");
            var phases = new HashSet<string>();
            var t0 = DateTime.UtcNow;
            var path = await YtDlp.DownloadAsync(md, o, dir, YtDlp.MakeStamp(), new ProcessHandle(), u => { lock (phases) phases.Add(u.Phase ?? "download"); });
            var p = await Ffmpeg.ProbeAsync(path);
            report.Add($"file={Path.GetFileName(path)}");
            report.Add($"phases={string.Join(",", phases)}");
            report.Add($"seconds={(DateTime.UtcNow - t0).TotalSeconds:0.0}");
            report.Add($"duration={p?.Duration?.ToString("0.00", CultureInfo.InvariantCulture) ?? "?"} (wanted {end - start:0.00})");
            report.Add($"video={p?.VideoCodec} {p?.Height}p, audio={p?.AudioCodec}");
            var lengthOk = p?.Duration is { } d && Math.Abs(d - (end - start)) <= 1.5;
            var picture = p?.VideoCodec != null;
            var ok = lengthOk && picture && p?.AudioCodec != null;
            report.Add(ok ? "RESULT: OK" : !lengthOk ? "RESULT: WRONG LENGTH" : "RESULT: PICTURE OR SOUND MISSING");
            return ok ? 0 : 2;
        }
        catch (Exception e)
        {
            report.Add("RESULT: FAILED " + e.Message);
            return 1;
        }
        finally
        {
            WarmYtDlp.Close();
            report.Add($"left behind: {Directory.GetFiles(AppInfo.TempDir).Length} files, {Directory.GetDirectories(AppInfo.RunDir).Length} unpacked tools");
            File.WriteAllLines(Path.Combine(dir, "test-download.txt"), report);
        }
    }
}
