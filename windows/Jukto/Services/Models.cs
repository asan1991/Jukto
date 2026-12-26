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
    /// The best size by its usual name (2160 for 4K, also when the film is only 1606 lines high).
    public int? MaxHeight { get; set; }
    /// The sizes, sound tracks and small pictures the site has. Not kept for a download continued after a restart.
    [System.Text.Json.Serialization.JsonIgnore] public MediaOffer Offer { get; set; } = new();
    /// Language codes of the separate sound tracks the site offers (e.g. dubbed YouTube videos).
    public List<string> AudioLanguages { get; set; } = new();
    public List<SubtitleTrack> SubtitleTracks { get; set; } = new();
    /// A stream the browser extension saw the page play: the page is sent as Referer.
    public string? Referer { get; set; }
    public bool Sniffed { get; set; }
    public bool Impersonate { get; set; }
    /// Browser whose cookies were needed to read the page (e.g. "firefox").
    public string? Browser { get; set; }
    /// The `yt-dlp -J` answer of a single video, reused by the download (no second extraction).
    [System.Text.Json.Serialization.JsonIgnore] public byte[]? Info { get; set; }

    /// The track to start with: the language of Windows, else any real subtitles, else automatic ones.
    [System.Text.Json.Serialization.JsonIgnore] public SubtitleTrack? PreferredSubtitles
    {
        get
        {
            var ui = System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName;
            return SubtitleTracks.FirstOrDefault(t => !t.IsAuto && t.Code.StartsWith(ui)) ?? SubtitleTracks.FirstOrDefault(t => !t.IsAuto) ?? SubtitleTracks.FirstOrDefault();
        }
    }
}

public enum OutputFormat { Mp4, Webm, Mp3, Mov }
public enum SubtitleMode { Off, Embed, Srt, Vtt }
/// The three things the window lets one choose between.
public enum SaveKind { Video, Audio, Extras }
public enum CoverMode { Off, File, Embed }

public sealed class DownloadOptions
{
    public OutputFormat Format { get; set; } = OutputFormat.Mp4;
    /// null = the highest the video has, else the shorter side in pixels (1606 for "4K" of a wide film).
    public int? Height { get; set; }
    /// Extras: only subtitle files and / or the cover are saved. Audio with Original: the sound track as the site has it.
    public SaveKind Kind { get; set; } = SaveKind.Video;
    public bool Original { get; set; }
    /// null = the site's default, "*" = every sound track, otherwise a language code.
    public string? AudioTrack { get; set; }
    /// Compress the file to at most this many megabytes.
    public int? TargetSizeMb { get; set; }
    public double? ClipStart { get; set; }
    public double? ClipEnd { get; set; }
    public SubtitleMode Subtitles { get; set; } = SubtitleMode.Off;
    public SubtitleTrack? SubtitleTrack { get; set; }
    public CoverMode Cover { get; set; } = CoverMode.Off;

    public bool IsAudio => Format == OutputFormat.Mp3;
    /// No video file at the end: the original sound track, or subtitle and cover files.
    public bool ExtrasOnly => Kind == SaveKind.Extras || (Kind == SaveKind.Audio && Original);
    public bool FilesOnly => Kind == SaveKind.Extras;
    public bool HasClip => ClipStart.HasValue || ClipEnd.HasValue;

    public string Summary
    {
        get
        {
            if (Kind == SaveKind.Extras) return "Subtitles / cover";
            if (ExtrasOnly) return "Original sound";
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

    /// Like Timecode, with a decimal when it isn't a whole second (1:23.5).
    public static string PreciseTimecode(double secs)
    {
        var whole = Math.Floor(secs + 0.0001);
        var tenth = (int)Math.Floor((secs - whole) * 10 + 0.0001);
        return Timecode(whole) + (tenth > 0 ? "." + tenth : "");
    }

    /// 1 400 000 000 → "1.4 GB", 248 000 000 → "248 MB".
    public static string Size(double b) => b >= 999_500_000 ? (b / 1e9).ToString("0.0", System.Globalization.CultureInfo.InvariantCulture) + " GB"
                                                            : $"{Math.Max(1, (int)Math.Round(b / 1e6))} MB";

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
        >= 2880 => "5K",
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
