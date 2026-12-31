using System.IO;
using System.Net.Http;
using System.Net.Http.Json;
using System.Text;

namespace Jukto.Services;

/// "Report a Problem": the same report the Mac app sends, to the same collector (a Google Apps Script that adds a
/// row to the developer's sheet; its address is read from docs/report-endpoint.txt in the repository). Nothing is sent
/// unless the person presses Send.
public sealed class ProblemReport
{
    public string reportID { get; set; } = Guid.NewGuid().ToString().ToUpperInvariant();
    public string app { get; set; } = AppInfo.Name;
    public string version { get; set; } = AppInfo.Version;
    public string build { get; set; } = AppInfo.Version;
    public string variant { get; set; } = "Windows " + (Environment.Is64BitOperatingSystem ? "x64" : "x86");
    // The collector's column is called macOS: on Windows it holds the Windows version.
    public string macOS { get; set; } = AppInfo.WindowsVersion;
    public string model { get; set; } = "PC";
    public string cpu { get; set; } = Environment.GetEnvironmentVariable("PROCESSOR_IDENTIFIER") ?? "?";
    public bool rosetta { get; set; }
    public int memoryGB { get; set; } = (int)Math.Round(GC.GetGCMemoryInfo().TotalAvailableMemoryBytes / 1_073_741_824.0);
    public string locale { get; set; } = System.Globalization.CultureInfo.CurrentCulture.Name;
    public string components { get; set; } = "";
    public string comment { get; set; } = "";
    public string contact { get; set; } = "";
    public string crashName { get; set; } = "";
    public string crashSummary { get; set; } = "";
    public string crashLog { get; set; } = "";
    public string events { get; set; } = "";

    public string Text
    {
        get
        {
            var sb = new StringBuilder();
            sb.AppendLine($"Jukto {version} ({variant}) — {macOS}");
            sb.AppendLine($"CPU: {cpu}, RAM: {memoryGB} GB, locale: {locale}");
            if (components.Length > 0) sb.AppendLine("Components: " + components);
            if (comment.Length > 0) sb.AppendLine().AppendLine("What happened:").AppendLine(comment);
            if (contact.Length > 0) sb.AppendLine("Contact: " + contact);
            if (crashSummary.Length > 0) sb.AppendLine().AppendLine("Crash: " + crashSummary);
            if (crashLog.Length > 0) sb.AppendLine(crashLog);
            if (events.Length > 0) sb.AppendLine().AppendLine("Recent events:").AppendLine(events);
            sb.AppendLine("Report ID: " + reportID);
            return sb.ToString();
        }
    }
}

public static class Reporter
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(30) };
    private static string CrashFile => Path.Combine(AppInfo.DataDir, "last-crash.txt");

    public static async Task<string?> EndpointAsync()
    {
        try
        {
            var s = (await Http.GetStringAsync($"https://raw.githubusercontent.com/{AppInfo.Repo}/main/docs/report-endpoint.txt")).Trim();
            var line = s.Split('\n').Select(l => l.Trim()).FirstOrDefault(l => l.StartsWith("https://") && !l.Contains(' '));
            return line;
        }
        catch { return null; }
    }

    public static async Task SendAsync(ProblemReport r)
    {
        var url = await EndpointAsync() ?? throw new JuktoException(L("Reports can't be sent right now. Use “Open on GitHub” or “Save to File”."));
        using var req = new HttpRequestMessage(HttpMethod.Post, url) { Content = JsonContent.Create(r) };
        req.Headers.UserAgent.ParseAdd(AppInfo.UserAgent);
        using var resp = await Http.SendAsync(req);
        var body = await resp.Content.ReadAsStringAsync();
        if (!resp.IsSuccessStatusCode || !body.Replace(" ", "").Contains("\"ok\":true"))
            throw new JuktoException(L("The report server answered {0}. Try again later or use “Open on GitHub”.", (int)resp.StatusCode));
    }

    public static string GitHubIssueUrl(ProblemReport r)
    {
        var body = r.Text;
        if (body.Length > 5500) body = body[..5500] + "\n…";
        var title = r.crashSummary.Length == 0 ? $"Problem report: Jukto {r.version} (Windows)" : $"Crash: Jukto {r.version} (Windows)";
        return $"https://github.com/{AppInfo.Repo}/issues/new?title={Uri.EscapeDataString(title)}&body={Uri.EscapeDataString(body)}&labels=crash-report";
    }

    public static string SaveToFile(ProblemReport r)
    {
        var dir = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
        var path = Path.Combine(dir, $"Jukto-report-{r.reportID[..8]}.txt");
        File.WriteAllText(path, r.Text);
        return path;
    }

    // MARK: crashes
    public static void RecordCrash(Exception e)
    {
        try { File.WriteAllText(CrashFile, $"{e.GetType().Name}\n{Log.Redact(e.Message)}\n{Log.Redact(e.ToString())}"); } catch { }
        Log.Record("crash", e.GetType().Name + ": " + e.Message);
    }

    /// The crash from the last run (once): name, summary, details.
    public static (string name, string summary, string log)? TakeLastCrash()
    {
        try
        {
            if (!File.Exists(CrashFile)) return null;
            var lines = File.ReadAllLines(CrashFile);
            File.Delete(CrashFile);
            if (lines.Length < 2) return null;
            return (lines[0], lines[1], string.Join("\n", lines.Skip(2)));
        }
        catch { return null; }
    }
}
