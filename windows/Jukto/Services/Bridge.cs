using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Jukto.Services;

/// A tiny HTTP server on 127.0.0.1 for the Jukto browser extension (the same as BrowserBridge.swift on the Mac).
/// A click on a site reaches the running Jukto at once: no "Open Jukto?" question from Chrome, no second Jukto.exe
/// starting up to hand over a jukto:// link, and no window coming to the front. When Jukto isn't running, the
/// extension falls back to the jukto:// link, which starts it.
///
///     POST /v1/ping      {"token":…}                                    → {"ok":true,"app":"Jukto","version":…}; a video plays: get yt-dlp ready
///     POST /v1/prepare   {"token":…,"url":…,"media":…}                  → starts reading the page (pointer on the tag)
///     POST /v1/download  {"token":…,"mode":"best|mp3|open","url":…,"media":…,"title":…} → as jukto://download / open
///
/// Only requests with the secret token are accepted. Jukto writes it into the extension's own folder
/// (jukto-settings.json, which web pages can't read), so a web page can't start downloads through this port.
/// Requests must also come from an extension (Origin chrome-extension://…) and name 127.0.0.1 / localhost.
public static class Bridge
{
    public static readonly int[] Ports = { 47130, 47131, 47132 };
    public static int? Port { get; private set; }
    private static TcpListener? _listener;

    /// Called on the UI thread for every accepted download / open request.
    public static Action<BrowserRequest>? OnRequest;

    /// Created once, kept in settings.json.
    public static string Token
    {
        get
        {
            var s = Settings.Current;
            if (s.BridgeToken is { Length: >= 32 } t) return t;
            s.BridgeToken = Convert.ToHexString(RandomNumberGenerator.GetBytes(24)).ToLowerInvariant();
            s.Save();
            return s.BridgeToken;
        }
    }

    public static void Start()
    {
        foreach (var p in Ports)
        {
            try
            {
                var l = new TcpListener(IPAddress.Loopback, p);
                l.Server.ExclusiveAddressUse = true;
                l.Start();
                _listener = l; Port = p;
                _ = Task.Run(() => AcceptLoop(l));
                break;
            }
            catch (SocketException) { }
        }
        ChromeExtension.WriteSettings();   // the extension learns the port and the token
    }

    public static void Stop() { try { _listener?.Stop(); } catch { } }

    private static async Task AcceptLoop(TcpListener l)
    {
        while (true)
        {
            TcpClient c;
            try { c = await l.AcceptTcpClientAsync(); }
            catch { return; }
            _ = Task.Run(() => Serve(c));
        }
    }

    private static async Task Serve(TcpClient c)
    {
        using var _ = c;
        try
        {
            c.ReceiveTimeout = c.SendTimeout = 10_000;
            using var cts = new CancellationTokenSource(10_000);
            var s = c.GetStream();
            var buf = new List<byte>();
            var chunk = new byte[16_384];
            Request? req = null;
            while (req == null)
            {
                var n = await s.ReadAsync(chunk, cts.Token);
                if (n <= 0 || buf.Count > 256 * 1024) return;
                buf.AddRange(chunk.AsSpan(0, n).ToArray());
                req = Request.Parse(buf.ToArray());
            }
            var (status, body, cors) = Handle(req);
            var json = Encoding.UTF8.GetBytes(body.ToJsonString());
            var head = $"HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {json.Length}\r\n" +
                       $"Cache-Control: no-store\r\n{cors}Connection: close\r\n\r\n";
            await s.WriteAsync(Encoding.ASCII.GetBytes(head), cts.Token);
            await s.WriteAsync(json, cts.Token);
        }
        catch { }
    }

    private static (string status, JsonObject body, string cors) Handle(Request r)
    {
        r.Headers.TryGetValue("origin", out var origin);
        r.Headers.TryGetValue("host", out var host);
        var fromExtension = origin?.StartsWith("chrome-extension://") == true;
        var local = host != null && (host.StartsWith("127.0.0.1:") || host.StartsWith("localhost:", StringComparison.OrdinalIgnoreCase));
        var cors = fromExtension
            ? $"Access-Control-Allow-Origin: {origin}\r\nAccess-Control-Allow-Methods: POST, OPTIONS\r\n" +
              "Access-Control-Allow-Headers: content-type\r\nAccess-Control-Allow-Private-Network: true\r\nVary: Origin\r\n"
            : "";
        JsonObject No() => new() { ["ok"] = false };
        if (!fromExtension || !local) return ("403 Forbidden", No(), cors);
        if (r.Method == "OPTIONS") return ("204 No Content", new JsonObject(), cors);
        JsonObject? b = null;
        try { b = JsonNode.Parse(r.Body) as JsonObject; } catch { }
        if (r.Method != "POST" || b == null || Str(b, "token") is not { } t ||
            !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(t), Encoding.UTF8.GetBytes(Token)))
            return ("403 Forbidden", No(), cors);

        string? Web(string k) => Str(b, k) is { } v && Uri.TryCreate(v, UriKind.Absolute, out var u) && (u.Scheme == "http" || u.Scheme == "https") && u.Host.Length > 0 ? v : null;
        switch (r.Path)
        {
            case "/v1/ping":
                WarmYtDlp.Prepare(WarmYtDlp.Role.Analyze);      // a video is playing in the browser: be ready for a click
                return ("200 OK", new JsonObject { ["ok"] = true, ["app"] = "Jukto", ["version"] = AppInfo.Version }, cors);
            case "/v1/prepare":
                if (Web("url") is { } pageToRead) Prefetch.Prepare(pageToRead);
                return ("200 OK", new JsonObject { ["ok"] = true }, cors);
            case "/v1/download":
                var mode = (Str(b, "mode") ?? "best").ToLowerInvariant() switch { "mp3" => "mp3", "open" => "open", _ => "best" };
                var media = Web("media");
                var page = Web("url") ?? media;
                if (page == null) return ("400 Bad Request", No(), cors);
                var title = Str(b, "title");
                if (title is { Length: > 200 }) title = title[..200];
                var req = new BrowserRequest(mode, page, media, string.IsNullOrEmpty(title) ? null : title);
                System.Windows.Application.Current?.Dispatcher.BeginInvoke(() => OnRequest?.Invoke(req));
                return ("200 OK", new JsonObject { ["ok"] = true }, cors);
            default:
                return ("404 Not Found", No(), cors);
        }
    }

    private static string? Str(JsonObject o, string k) { try { return o[k]?.GetValue<string>(); } catch { return null; } }

    /// One HTTP request; null until all of it (headers and Content-Length bytes of body) has arrived.
    private sealed record Request(string Method, string Path, Dictionary<string, string> Headers, byte[] Body)
    {
        public static Request? Parse(byte[] data)
        {
            var end = IndexOf(data, "\r\n\r\n"u8);
            if (end < 0) return null;
            var lines = Encoding.ASCII.GetString(data, 0, end).Split("\r\n");
            var first = lines[0].Split(' ');
            if (first.Length < 2) return null;
            var h = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var l in lines.Skip(1))
            {
                var i = l.IndexOf(':');
                if (i > 0) h[l[..i].Trim().ToLowerInvariant()] = l[(i + 1)..].Trim();
            }
            var length = h.TryGetValue("content-length", out var cl) && int.TryParse(cl, out var n) ? n : 0;
            var start = end + 4;
            if (length < 0 || data.Length - start < length) return null;
            return new Request(first[0].ToUpperInvariant(), first[1].Split('?')[0], h, data[start..(start + length)]);
        }

        private static int IndexOf(byte[] data, ReadOnlySpan<byte> pattern) => data.AsSpan().IndexOf(pattern);
    }
}

/// Pages read ahead of the click: when the pointer rests on the Jukto tag, the extension asks Jukto to start
/// reading the page, so by the time "Download" is clicked the video's information is (nearly) ready.
public static class Prefetch
{
    private static readonly ConcurrentDictionary<string, (Task<VideoMetadata> task, DateTime at)> Tasks = new();
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(8);   // stream addresses stay valid much longer

    public static void Prepare(string url) => _ = Get(url);

    /// The page's information: the read already running (or just finished) for it, else a new one.
    public static Task<VideoMetadata> Get(string url)
    {
        var now = DateTime.UtcNow;
        foreach (var (k, v) in Tasks) if (now - v.at > Lifetime) Tasks.TryRemove(k, out _);
        var entry = Tasks.GetOrAdd(url, u =>
        {
            var t = Task.Run(() => YtDlp.FetchMetadataAsync(u, CancellationToken.None));
            t.ContinueWith(f => _ = f.Exception, TaskContinuationOptions.OnlyOnFaulted);   // a failed read ahead is fine
            return (t, now);
        });
        if (Tasks.Count > 24)
        {
            var oldest = Tasks.OrderBy(kv => kv.Value.at).First().Key;
            if (oldest != url) Tasks.TryRemove(oldest, out _);
        }
        return entry.task;
    }

    /// Used (or failed): the next click reads the page afresh.
    public static void Forget(string url) => Tasks.TryRemove(url, out _);
}
