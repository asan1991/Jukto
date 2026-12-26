using System.Collections.Concurrent;
using System.IO;
using System.Net.Http;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Jukto.Services;

/// Pictures from the web (covers, the small frames along a video), decoded off the window's thread and kept in memory.
/// Windows can only read WebP covers when a Store extension is installed; without it ffmpeg turns them into PNG.
public static class Pictures
{
    private static readonly HttpClient Http = MakeClient();
    private static readonly ConcurrentDictionary<string, Task<BitmapSource?>> Known = new();
    private static readonly ConcurrentQueue<string> Order = new();
    private const int Limit = 80;

    private static HttpClient MakeClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(20), MaxResponseContentBufferSize = 40 << 20 };
        c.DefaultRequestHeaders.UserAgent.ParseAdd($"Jukto/{AppInfo.Version}");
        return c;
    }

    /// The picture, at most `width` pixels wide (0 = as it is); null when the address has none.
    public static async Task<BitmapSource?> LoadAsync(string? url, int width)
    {
        if (string.IsNullOrEmpty(url) || !Uri.TryCreate(url, UriKind.Absolute, out var u) || (u.Scheme != "https" && u.Scheme != "http" && !u.IsFile)) return null;
        var key = width + " " + url;
        var task = Known.GetOrAdd(key, _ =>
        {
            Order.Enqueue(key);
            while (Order.Count > Limit && Order.TryDequeue(out var old)) Known.TryRemove(old, out Task<BitmapSource?>? _);
            return Task.Run(() => FetchAsync(u, width));
        });
        var image = await task;
        if (image == null) Known.TryRemove(key, out _);         // a passing network problem is not remembered
        return image;
    }

    private static async Task<BitmapSource?> FetchAsync(Uri u, int width)
    {
        try
        {
            var data = u.IsFile ? await File.ReadAllBytesAsync(u.LocalPath) : await Http.GetByteArrayAsync(u);
            try { return Decode(data, width); }
            catch { return await ThroughFfmpeg(data) is { } png ? Decode(png, width) : null; }
        }
        catch { return null; }
    }

    private static BitmapSource Decode(byte[] data, int width)
    {
        using var s = new MemoryStream(data);
        var natural = BitmapDecoder.Create(s, BitmapCreateOptions.DelayCreation | BitmapCreateOptions.IgnoreColorProfile, BitmapCacheOption.None).Frames[0].PixelWidth;
        s.Position = 0;
        var b = new BitmapImage();
        b.BeginInit();
        b.CreateOptions = BitmapCreateOptions.IgnoreColorProfile;
        b.CacheOption = BitmapCacheOption.OnLoad;
        if (width > 0 && natural > width) b.DecodePixelWidth = width;
        b.StreamSource = s;
        b.EndInit();
        b.Freeze();
        return b;
    }

    private static async Task<byte[]?> ThroughFfmpeg(byte[] data)
    {
        string a = Path.Combine(AppInfo.TempDir, $"cover-{Guid.NewGuid():N}"), b = a + ".png";
        try
        {
            await File.WriteAllBytesAsync(a, data);
            var code = await ProcessRunner.RunAsync(AppInfo.FFmpeg, new[] { "-v", "error", "-y", "-i", a, "-frames:v", "1", b }, _ => { });
            return code == 0 && File.Exists(b) ? await File.ReadAllBytesAsync(b) : null;
        }
        catch { return null; }
        finally { foreach (var f in new[] { a, b }) try { File.Delete(f); } catch { } }
    }

    /// Where a cover can be found, best first. YouTube's are known from the address alone, so there is something to
    /// look at while the page is still being read; and each has a JPEG beside the WebP that yt-dlp names.
    public static List<string> Covers(string? thumbnail, string? page)
    {
        var list = new List<string>();
        void Add(string? u) { if (!string.IsNullOrEmpty(u) && !list.Contains(u)) list.Add(u); }
        if (thumbnail != null && thumbnail.Contains("ytimg.com/vi_webp/")) Add(thumbnail.Replace("/vi_webp/", "/vi/").Replace(".webp", ".jpg"));
        else Add(thumbnail);
        if (YouTubeId(page) is { } id) { Add($"https://i.ytimg.com/vi/{id}/hq720.jpg"); Add($"https://i.ytimg.com/vi/{id}/mqdefault.jpg"); }
        Add(thumbnail);
        return list;
    }

    private static string? YouTubeId(string? page)
    {
        if (page == null || PlatformInfo.Detect(page) != Platform.YouTube || !Uri.TryCreate(page, UriKind.Absolute, out var u)) return null;
        var parts = u.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        string? id = null;
        if (u.Host.EndsWith("youtu.be", StringComparison.OrdinalIgnoreCase)) id = parts.FirstOrDefault();
        else if (parts.FirstOrDefault() == "watch") id = u.Query.TrimStart('?').Split('&').FirstOrDefault(q => q.StartsWith("v="))?[2..];
        else if (parts.Length >= 2 && parts[0] is "shorts" or "live" or "embed" or "v") id = parts.ElementAtOrDefault(1);
        return id is { Length: 11 } && id.All(c => char.IsAsciiLetterOrDigit(c) || c is '-' or '_') ? id : null;
    }

    /// The first of `urls` that exists.
    public static async Task<BitmapSource?> FirstAsync(IEnumerable<string> urls, int width)
    {
        foreach (var u in urls) if (await LoadAsync(u, width) is { } b) return b;
        return null;
    }

    /// A small, soft copy to lie enlarged behind a picture that is taller than wide (cheaper than a live blur).
    public static BitmapSource Soft(BitmapSource p)
    {
        const int W = 64;
        var k = (double)W / p.PixelWidth;
        BitmapSource small = new FormatConvertedBitmap(new TransformedBitmap(p, new ScaleTransform(k, k)), PixelFormats.Bgr32, null, 0);
        int w = small.PixelWidth, h = small.PixelHeight, stride = w * 4;
        var a = new byte[stride * h];
        var b = new byte[a.Length];
        small.CopyPixels(a, stride, 0);
        // three passes of a box in each direction come close to a Gaussian
        void Pass(byte[] from, byte[] to, int length, int lines, int step, int line)
        {
            const int R = 4;
            for (var y = 0; y < lines; y++)
                for (var x = 0; x < length; x++)
                    for (var c = 0; c < 3; c++)
                    {
                        var sum = 0;
                        for (var d = -R; d <= R; d++) sum += from[y * line + Math.Clamp(x + d, 0, length - 1) * step + c];
                        to[y * line + x * step + c] = (byte)(sum / (2 * R + 1));
                    }
        }
        for (var i = 0; i < 3; i++) { Pass(a, b, w, h, 4, stride); Pass(b, a, h, w, stride, 4); }
        var soft = BitmapSource.Create(w, h, 96, 96, PixelFormats.Bgr32, null, a, stride);
        soft.Freeze();
        return soft;
    }

    /// The small picture of the moment `t`, cut out of its sheet.
    public static async Task<BitmapSource?> FrameAsync(Storyboard board, double t)
    {
        if (board.Tile(t) is not { } spot || await LoadAsync(board.Sheets[spot.sheet], 0) is not { } sheet) return null;
        // The last sheet is cut to the pictures it holds: past its end, the last one stands in.
        int w = board.TileWidth, h = board.TileHeight;
        if (sheet.PixelWidth < w || sheet.PixelHeight < h) return null;
        int x = Math.Min(spot.column, sheet.PixelWidth / w - 1), y = Math.Min(spot.row, sheet.PixelHeight / h - 1);
        var cut = new CroppedBitmap(sheet, new Int32Rect(x * w, y * h, w, h));
        cut.Freeze();
        return cut;
    }
}
