namespace Jukto.Services;

public sealed record SubtitleTrack(string Code, string Name, bool IsAuto)
{
    public override string ToString() => Name;
}

public sealed class VideoMetadata
{
    public string Title { get; set; } = "Untitled";
    public string? Uploader { get; set; }
    public double? Duration { get; set; }
    public string? Thumbnail { get; set; }
    public Platform Platform { get; set; }
    public string OriginalUrl { get; set; } = "";
    public string DownloadUrl { get; set; } = "";
    public int? MaxHeight { get; set; }
    public List<SubtitleTrack> SubtitleTracks { get; set; } = new();
    /// A stream the browser extension saw the page play: the page is sent as Referer.
    public string? Referer { get; set; }
    public bool Sniffed { get; set; }
    public bool Impersonate { get; set; }
    /// Browser whose cookies were needed to read the page (e.g. "firefox").
    public string? Browser { get; set; }
    /// The `yt-dlp -J` answer of a single video, reused by the download (no second extraction).
    public byte[]? Info { get; set; }

    public string DurationText => Duration is { } d ? Format.Timecode(d) : "";
    public string QualityText => MaxHeight is { } h ? "Up to " + Format.HeightName(h) : "";
}

public enum OutputFormat { Mp4, Webm, Mp3 }
public enum SubtitleMode { Off, Embed, Srt }
public enum CoverMode { Off, File, Embed }

public sealed class DownloadOptions
{
    public OutputFormat Format { get; set; } = OutputFormat.Mp4;
    /// null = the highest the video has.
    public int? Height { get; set; }
    public double? ClipStart { get; set; }
    public double? ClipEnd { get; set; }
    public SubtitleMode Subtitles { get; set; } = SubtitleMode.Off;
    public SubtitleTrack? SubtitleTrack { get; set; }
    public CoverMode Cover { get; set; } = CoverMode.Off;

    public bool IsAudio => Format == OutputFormat.Mp3;
    public bool HasClip => ClipStart.HasValue || ClipEnd.HasValue;

    public string Summary
    {
        get
        {
            var s = Format.ToString().ToUpperInvariant();
            if (!IsAudio) s += " · " + (Height is { } h ? Services.Format.HeightName(h) : "Max");
            if (HasClip) s += " · trimmed";
            return s;
        }
    }
}

/// Phase: null while downloading, else what is being done to the file ("Trimming").
public sealed record ProgressUpdate(double? Fraction, string Speed, string Eta, string Size, string? Phase = null);

public static class Format
{
    public static string Timecode(double secs)
    {
        if (double.IsNaN(secs) || secs < 0 || secs > 3_600_000) return "--:--";
        var t = (int)Math.Round(secs);
        int h = t / 3600, m = t % 3600 / 60, s = t % 60;
        return h > 0 ? $"{h}:{m:00}:{s:00}" : $"{m}:{s:00}";
    }

    /// "1:23", "1:02:03", "83", "83.5" → seconds.
    public static double? ParseTime(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var parts = text.Trim().Replace(',', '.').Split(':');
        if (parts.Length > 3) return null;
        double total = 0;
        foreach (var p in parts)
        {
            if (!double.TryParse(p, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v) || v < 0) return null;
            total = total * 60 + v;
        }
        return total;
    }

    public static string HeightName(int h) => h switch
    {
        >= 8640 => "16K",
        >= 4320 => "8K",
        >= 2160 => "4K",
        _ => h + "p",
    };

    public static string Bytes(double b)
    {
        if (double.IsNaN(b) || b < 0) b = 0;
        string[] u = { "bytes", "KB", "MB", "GB", "TB" };
        int i = 0;
        while (b >= 1000 && i < u.Length - 1) { b /= 1000; i++; }
        return i == 0 ? $"{b:0} {u[i]}" : $"{b:0.0} {u[i]}";
    }

    public static string SanitizeFileName(string s)
    {
        var bad = System.IO.Path.GetInvalidFileNameChars();
        var clean = new string(s.Select(c => bad.Contains(c) || char.IsControl(c) ? ' ' : c).ToArray()).Trim().TrimEnd('.');
        return clean.Length > 120 ? clean[..120] : clean;
    }
}
