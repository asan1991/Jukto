using System.Globalization;
using System.Text.Json.Nodes;

namespace Jukto.Services;

public enum Codec { Other, H264, Hevc, Vp9, Av1, Vp8, Aac, Opus }

/// One video or sound stream the site offers: just what the quality list needs to know
/// (the same as Jukto/Models/VideoQuality.swift in the Mac app).
/// Exact: the site gives the size itself; otherwise Bytes is worked out from the bit rate, which is often too high.
/// Deep: VP9 with 10-bit colour, which yt-dlp ranks after plain VP9.
public sealed record MediaStream(Codec Codec, int Fps, double? Bytes, bool Exact, bool Deep = false, double Kbps = 0, bool HasSound = false)
{
    public static Codec VideoCodec(string s)
    {
        var c = s.ToLowerInvariant();
        bool P(params string[] a) => a.Any(c.StartsWith);
        return P("avc", "h264") ? Codec.H264 : P("hev", "hvc", "h265") ? Codec.Hevc : P("vp9", "vp09") ? Codec.Vp9
             : P("av01", "av1") ? Codec.Av1 : P("vp8", "vp08") ? Codec.Vp8 : Codec.Other;
    }
    public static Codec SoundCodec(string s)
    {
        var c = s.ToLowerInvariant();
        return c.StartsWith("mp4a") || c.StartsWith("aac") ? Codec.Aac : c.StartsWith("opus") ? Codec.Opus : Codec.Other;
    }
    public static string Name(Codec c) => c switch
    { Codec.H264 => "H.264", Codec.Hevc => "HEVC", Codec.Vp9 => "VP9", Codec.Av1 => "AV1", Codec.Vp8 => "VP8", Codec.Aac => "AAC", Codec.Opus => "Opus", _ => "" };
}

/// One line of the quality list: a size the video really comes in.
/// Size: the usual name as a number, 2160 for every 4K video, also a 3840 × 1606 film or a vertical one.
/// Short: the shorter side in pixels, which is what yt-dlp calls the resolution.
public sealed record QualityChoice(int Size, int Short, List<MediaStream> Streams)
{
    public string Label => Math.Abs(Size - Short) * 20 <= Size || Short < Size ? Format.HeightName(Size) : Short + "p";

    private static readonly int[] Standard = { 8640, 4320, 2880, 2160, 1440, 1080, 720, 480, 360, 240, 144 };

    /// The usual size a picture of w × h belongs to: by its shorter side, or by its longer one for wide films.
    public static int StandardSize(int? width, int height)
    {
        int s = Math.Min(width ?? height, height), l = Math.Max(width ?? 0, height);
        foreach (var n in Standard) if (s >= n * 0.95 || l >= n * 16.0 / 9 * 0.95) return n;
        return s;
    }
}

/// YouTube's small pictures along the video (the ones its own seek bar shows), as sheets of tiles.
public sealed record Storyboard(List<string> Sheets, int Rows, int Columns, int TileWidth, int TileHeight, double SecondsPerTile)
{
    /// Which sheet and which tile on it show the moment `t`.
    public (int sheet, int column, int row)? Tile(double t)
    {
        if (Sheets.Count == 0 || SecondsPerTile <= 0 || Rows <= 0 || Columns <= 0) return null;
        var per = Rows * Columns;
        var n = Math.Min(Math.Max(0, (int)(t / SecondsPerTile)), Sheets.Count * per - 1);
        return (n / per, n % per % Columns, n % per / Columns);
    }
}

/// What the site offers, read from yt-dlp's answer.
public sealed class MediaOffer
{
    /// Biggest first.
    public List<QualityChoice> Choices { get; set; } = new();
    public List<MediaStream> Sounds { get; set; } = new();
    public Storyboard? Storyboard { get; set; }

    public MediaOffer() { }

    public MediaOffer(JsonArray? formats, double? duration)
    {
        static double? N(JsonNode? n) { try { return n?.GetValue<double>(); } catch { return null; } }
        static string S(JsonNode? n) { try { return n?.GetValue<string>() ?? ""; } catch { return ""; } }
        var byShort = new Dictionary<int, QualityChoice>();
        foreach (var f in formats?.OfType<JsonObject>() ?? Enumerable.Empty<JsonObject>())
        {
            string v = S(f["vcodec"]), a = S(f["acodec"]);
            if (S(f["protocol"]) == "mhtml")
            {
                if (N(f["width"]) is not { } w || N(f["height"]) is not { } h || N(f["rows"]) is not { } r || N(f["columns"]) is not { } c
                    || N(f["fps"]) is not > 0 || w <= (Storyboard?.TileWidth ?? 0)) continue;
                var sheets = (f["fragments"] as JsonArray)?.OfType<JsonObject>().Select(x => S(x["url"])).Where(u => u.Length > 0).ToList();
                if (sheets is { Count: > 0 }) Storyboard = new Storyboard(sheets, (int)r, (int)c, (int)w, (int)h, 1 / N(f["fps"])!.Value);
                continue;
            }
            var kbps = N(f["tbr"]) ?? 0;
            var exact = N(f["filesize"]) != null;
            var bytes = N(f["filesize"]) ?? N(f["filesize_approx"]) ?? (kbps > 0 && duration is { } d ? kbps * 125 * d : null);
            if (v == "none")
            {
                if (a != "none") Sounds.Add(new MediaStream(MediaStream.SoundCodec(a), 0, bytes, exact, Kbps: kbps));
            }
            else if (N(f["height"]) is > 0 and var hh)
            {
                int height = (int)hh; int? width = N(f["width"]) is { } ww ? (int)ww : null;
                var s = Math.Min(width ?? height, height);
                if (!byShort.TryGetValue(s, out var choice))
                    byShort[s] = choice = new QualityChoice(QualityChoice.StandardSize(width, height), s, new());
                choice.Streams.Add(new MediaStream(MediaStream.VideoCodec(v), (int)Math.Round(N(f["fps"]) ?? 0), bytes, exact,
                                                   v.StartsWith("vp9.2") || v.StartsWith("vp09.02"), kbps, a != "none"));
            }
        }
        Choices = byShort.Values.OrderByDescending(c => c.Short).ToList();
    }

    /// The line a wish like "1080p at most" (null = the best there is) comes to.
    public QualityChoice? Choice(int? wish) => wish is { } w ? Choices.FirstOrDefault(c => c.Size <= w) ?? Choices.LastOrDefault() : Choices.FirstOrDefault();

    // MARK: what will come down (the same preferences as YtDlp.FormatArgs)
    public sealed record Expected(Codec Codec, int Fps, double? Bytes, bool Exact);

    public Expected? Estimate(QualityChoice c, OutputFormat container)
    {
        var mp4 = container is OutputFormat.Mp4 or OutputFormat.Mov;
        var order = mp4 ? new[] { Codec.H264, Codec.Vp8, Codec.Hevc, Codec.Vp9, Codec.Av1 } : new[] { Codec.Vp9, Codec.Hevc, Codec.H264, Codec.Vp8, Codec.Av1 };
        int Rank(MediaStream s) { var i = Array.IndexOf(order, s.Codec); return (i < 0 ? order.Length : i) * 2 + (s.Deep ? 1 : 0); }
        var codecFirst = container == OutputFormat.Mov;
        var v = c.Streams.OrderBy(s => codecFirst ? Rank(s) : 0).ThenByDescending(s => s.Fps).ThenBy(Rank)
                         .ThenByDescending(s => s.Exact).ThenByDescending(s => s.Bytes ?? 0).FirstOrDefault();
        if (v == null) return null;
        var sound = v.HasSound ? 0 : SoundBytes(mp4 ? Codec.Aac : Codec.Opus) ?? 0;
        return new Expected(v.Codec, v.Fps, v.Bytes + sound, v.Exact);
    }

    /// The size of the best sound track, of the given kind when there is one.
    public double? SoundBytes(Codec? codec = null)
    {
        var all = Sounds.Where(s => codec == null || s.Codec == codec).ToList();
        if (all.Count == 0) all = Sounds;
        var exact = all.Where(s => s.Exact).ToList();
        return (exact.Count > 0 ? exact : all).MaxBy(s => s.Kbps)?.Bytes;
    }
}
