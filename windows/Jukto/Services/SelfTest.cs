using System.Globalization;
using System.IO;

namespace Jukto.Services;

/// `Jukto.exe --test-download <url> <folder> <start> <end> [--duration <s>] [--sections]` (used by CI):
/// reads the link, downloads the part start…end exactly as the app does (fetch whole + cut here, or with
/// --sections let ffmpeg stream only that part), and checks the saved file's length. Writes test-download.txt.
public static class SelfTest
{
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
