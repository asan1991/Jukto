using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Jukto.Services;

/// What a release says about its Windows build (asset Jukto-<ver>-Windows-update.json, made by
/// windows/scripts/make-release.ps1):
///   files  — SHA-256 of every file of the installed app (paths relative to the install folder)
///   patch  — the small update: only the files that changed since the previous release
///   setup  — the full installer
public sealed class UpdateManifest
{
    [JsonPropertyName("version")] public string Version { get; set; } = "";
    [JsonPropertyName("files")] public Dictionary<string, string> Files { get; set; } = new();
    [JsonPropertyName("patch")] public AssetInfo? Patch { get; set; }
    [JsonPropertyName("setup")] public AssetInfo? Setup { get; set; }

    public sealed class AssetInfo
    {
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("sha256")] public string Sha256 { get; set; } = "";
        [JsonPropertyName("size")] public long Size { get; set; }
        [JsonPropertyName("files")] public List<string> Files { get; set; } = new();
    }
}

public sealed class UpdatePlan
{
    public required string Tag { get; init; }
    public required string Version { get; init; }
    public required UpdateManifest Manifest { get; init; }
    /// The files this install needs (relative paths); empty means it already is that version.
    public required List<string> Needed { get; init; }
    public required bool UsePatch { get; init; }
    /// Where the release files are: GitHub, or a local folder for the CI update test (--test-update).
    public required string Source { get; init; }
    public bool LocalTest { get; init; }
    public long DownloadSize => UsePatch ? Manifest.Patch?.Size ?? 0 : Manifest.Setup?.Size ?? 0;
}

public static class Updater
{
    private static readonly HttpClient Http = MakeClient(true);
    private static readonly HttpClient NoRedirect = MakeClient(false);
    private static string RepoUrl => "https://github.com/" + AppInfo.Repo;
    private const string OldSuffix = ".jukto-old";

    private static HttpClient MakeClient(bool follow)
    {
        var c = new HttpClient(new HttpClientHandler { AllowAutoRedirect = follow }) { Timeout = TimeSpan.FromMinutes(30) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd(AppInfo.UserAgent);
        return c;
    }

    /// The newest published release, from GitHub's /releases/latest redirect (no API rate limit).
    public static async Task<string> LatestTagAsync(string repoUrl)
    {
        using var req = new HttpRequestMessage(HttpMethod.Head, repoUrl + "/releases/latest");
        using var resp = await NoRedirect.SendAsync(req);
        var loc = resp.Headers.Location?.ToString() ?? "";
        var i = loc.IndexOf("/tag/", StringComparison.Ordinal);
        if (i < 0) throw new JuktoException(L("Couldn't read the latest release version."));
        var tag = Uri.UnescapeDataString(loc[(i + 5)..]).Trim('/');
        if (tag.Length == 0 || !tag.All(c => char.IsLetterOrDigit(c) || c is '.' or '-' or '_')) throw new JuktoException(L("Unexpected release name."));
        return tag;
    }

    public static string VersionOf(string tag) => tag.StartsWith('v') || tag.StartsWith('V') ? tag[1..] : tag;

    public static bool IsNewer(string candidate, string current)
    {
        static Version P(string s) { var core = s.Split('-', '+')[0]; return System.Version.TryParse(core.Count(c => c == '.') == 0 ? core + ".0" : core, out var v) ? v : new Version(0, 0); }
        return P(candidate) > P(current);
    }

    /// nil = Jukto is up to date.
    public static async Task<UpdatePlan?> CheckAsync()
    {
        var tag = await LatestTagAsync(RepoUrl);
        var version = VersionOf(tag);
        if (!IsNewer(version, AppInfo.Version)) return null;
        var url = $"{RepoUrl}/releases/download/{tag}/Jukto-{version}-Windows-update.json";
        using var resp = await Http.GetAsync(url);
        if (!resp.IsSuccessStatusCode)
            throw new JuktoException(L("Jukto {0} is out, but its Windows version isn't ready yet. Try again a little later.", version));
        var manifest = JsonSerializer.Deserialize<UpdateManifest>(await resp.Content.ReadAsStringAsync())
                       ?? throw new JuktoException(L("Couldn't read the update information."));
        return await PlanAsync(manifest, tag, $"{RepoUrl}/releases/download/{tag}/", false);
    }

    private static async Task<UpdatePlan> PlanAsync(UpdateManifest manifest, string tag, string source, bool localTest)
    {
        var version = manifest.Version;
        var needed = await Task.Run(() => manifest.Files
            .Where(kv => !SafeRelative(kv.Key) || !string.Equals(HashOrNull(Path.Combine(AppInfo.InstallDir, kv.Key)), kv.Value, StringComparison.OrdinalIgnoreCase))
            .Select(kv => kv.Key).ToList());
        var patch = manifest.Patch;
        var usePatch = patch != null && needed.All(SafeRelative) && needed.All(n => patch.Files.Contains(n, StringComparer.OrdinalIgnoreCase))
                       && CanWrite(AppInfo.InstallDir) && File.Exists(AppInfo.ExePath);
        if (!usePatch && manifest.Setup == null) throw new JuktoException(L("The release has no Windows installer."));
        return new UpdatePlan { Tag = tag, Version = version, Manifest = manifest, Needed = needed, UsePatch = usePatch, Source = source, LocalTest = localTest };
    }

    /// CI only (windows.yml): applies the release in a local folder to this installed Jukto the way the in-app update
    /// does, without restarting, and writes what it did to <folder>\update-test.txt. Returns the exit code.
    public static async Task<int> TestUpdateAsync(string folder)
    {
        var report = Path.Combine(folder, "update-test.txt");
        try
        {
            var json = Directory.GetFiles(folder, "Jukto-*-Windows-update.json").Single();
            var manifest = JsonSerializer.Deserialize<UpdateManifest>(await File.ReadAllTextAsync(json))!;
            var plan = await PlanAsync(manifest, "v" + manifest.Version, folder, true);
            await InstallAsync(plan, new Progress<double>(), relaunch: false);
            var wrong = manifest.Files.Where(kv => !string.Equals(HashOrNull(Path.Combine(AppInfo.InstallDir, kv.Key)), kv.Value, StringComparison.OrdinalIgnoreCase)).Select(kv => kv.Key).ToList();
            await File.WriteAllTextAsync(report, $"from {AppInfo.Version} to {plan.Version}\nused {(plan.UsePatch ? "patch" : "installer")}\n" +
                $"replaced {plan.Needed.Count} files: {string.Join(", ", plan.Needed)}\nmismatched after update: {wrong.Count}\n");
            return plan.UsePatch && wrong.Count == 0 ? 0 : 2;
        }
        catch (Exception e) { await File.WriteAllTextAsync(report, "failed: " + e); return 1; }
    }

    /// Downloads and installs. A patch replaces Jukto's own files in place and restarts Jukto; the full installer
    /// runs silently, closes Jukto and opens the new version. Returns when Jukto should quit.
    public static async Task InstallAsync(UpdatePlan plan, IProgress<double> progress, bool relaunch = true)
    {
        var work = Path.Combine(Path.GetTempPath(), "jukto-update-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(work);
        if (plan.UsePatch)
        {
            var p = plan.Manifest.Patch!;
            var zip = Path.Combine(work, p.Name);
            await FetchAsync(plan, p.Name, zip, p.Sha256, progress);
            var dir = Path.Combine(work, "files");
            ZipFile.ExtractToDirectory(zip, dir);
            // every file in the patch must be exactly the published one
            foreach (var rel in plan.Needed)
            {
                var f = Path.Combine(dir, rel);
                if (!File.Exists(f) || !string.Equals(Hash(f), plan.Manifest.Files[rel], StringComparison.OrdinalIgnoreCase))
                    throw new JuktoException(L("The update didn't match its checksum — nothing was changed."));
            }
            ApplyFiles(dir, plan.Needed);
            Log.Record("update", $"patched to {plan.Version} ({plan.Needed.Count} files)");
            if (relaunch) Process.Start(new ProcessStartInfo(AppInfo.ExePath, $"--after-update {Environment.ProcessId}") { UseShellExecute = false });
        }
        else
        {
            var s = plan.Manifest.Setup!;
            var exe = Path.Combine(work, s.Name);
            await FetchAsync(plan, s.Name, exe, s.Sha256, progress);
            if (!relaunch) return;
            Log.Record("update", $"installer for {plan.Version}");
            Process.Start(new ProcessStartInfo(exe, "/SILENT /SUPPRESSMSGBOXES /NORESTART /NOCANCEL /CLOSEAPPLICATIONS /SP-") { UseShellExecute = true });
        }
    }

    /// Moves each old file aside (Windows lets a running .exe/.dll be renamed, not overwritten) and puts the new one in.
    /// Any failure puts everything back.
    private static void ApplyFiles(string fromDir, List<string> files)
    {
        var done = new List<(string dest, string? old)>();
        try
        {
            foreach (var rel in files)
            {
                var dest = Path.Combine(AppInfo.InstallDir, rel);
                Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                string? old = null;
                if (File.Exists(dest))
                {
                    old = dest + OldSuffix;
                    if (File.Exists(old)) { try { File.Delete(old); } catch { old = dest + "." + Guid.NewGuid().ToString("N")[..8] + OldSuffix; } }
                    File.Move(dest, old);
                }
                done.Add((dest, old));
                File.Copy(Path.Combine(fromDir, rel), dest, true);
            }
        }
        catch (Exception e)
        {
            foreach (var (dest, old) in Enumerable.Reverse(done))
            {
                try { if (File.Exists(dest)) File.Delete(dest); if (old != null) File.Move(old, dest); } catch { }
            }
            throw new JuktoException(L("Couldn't replace Jukto's files: {0}", e.Message));
        }
    }

    /// Left over by the last patch (they were in use then): removed on the next start.
    public static void CleanupOldFiles()
    {
        try
        {
            foreach (var f in Directory.EnumerateFiles(AppInfo.InstallDir, "*" + OldSuffix, SearchOption.AllDirectories))
                try { File.Delete(f); } catch { }
        }
        catch { }
    }

    private static async Task FetchAsync(UpdatePlan plan, string name, string dest, string sha256, IProgress<double> progress)
    {
        if (plan.LocalTest)
        {
            File.Copy(Path.Combine(plan.Source, name), dest, true);
            if (!string.Equals(Hash(dest), sha256, StringComparison.OrdinalIgnoreCase)) throw new JuktoException(L("Checksum mismatch — update stopped for your safety."));
            return;
        }
        await DownloadAsync(plan.Source + name, dest, sha256, progress);
    }

    private static async Task DownloadAsync(string url, string dest, string sha256, IProgress<double> progress)
    {
        if (!url.StartsWith("https://")) throw new JuktoException(L("Refusing non-HTTPS download."));
        using var resp = await Http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead);
        if (!resp.IsSuccessStatusCode) throw new JuktoException(L("Download failed ({0}).", (int)resp.StatusCode));
        var total = resp.Content.Headers.ContentLength ?? 0;
        await using (var src = await resp.Content.ReadAsStreamAsync())
        await using (var fs = File.Create(dest))
        {
            var buf = new byte[1 << 16];
            long got = 0; int n;
            while ((n = await src.ReadAsync(buf)) > 0)
            {
                await fs.WriteAsync(buf.AsMemory(0, n));
                got += n;
                if (total > 0) progress.Report((double)got / total);
            }
        }
        if (!string.Equals(Hash(dest), sha256, StringComparison.OrdinalIgnoreCase))
        {
            try { File.Delete(dest); } catch { }
            throw new JuktoException(L("Checksum mismatch — update stopped for your safety."));
        }
    }

    public static string Hash(string file)
    {
        using var s = File.OpenRead(file);
        return Convert.ToHexString(SHA256.HashData(s)).ToLowerInvariant();
    }

    private static string? HashOrNull(string file) { try { return File.Exists(file) ? Hash(file) : null; } catch { return null; } }

    private static bool SafeRelative(string rel) =>
        !string.IsNullOrEmpty(rel) && !Path.IsPathRooted(rel) && !rel.Split('/', '\\').Any(p => p == ".." || p.Length == 0);

    private static bool CanWrite(string dir)
    {
        try
        {
            var probe = Path.Combine(dir, ".jukto-write-test");
            File.WriteAllText(probe, "");
            File.Delete(probe);
            return true;
        }
        catch { return false; }
    }

    // MARK: yt-dlp (sites change; yt-dlp keeps up). Installed into %LOCALAPPDATA%\Jukto\bin, never the install folder.
    public static async Task<string> UpdateYtDlpAsync(IProgress<double> progress)
    {
        var tag = await LatestTagAsync("https://github.com/yt-dlp/yt-dlp");
        var current = await YtDlp.VersionAsync();
        if (current == tag) return L("yt-dlp {0} is already the latest.", tag);
        var baseUrl = $"https://github.com/yt-dlp/yt-dlp/releases/download/{tag}/";
        var sums = await Http.GetStringAsync(baseUrl + "SHA2-256SUMS");
        var line = sums.Split('\n').FirstOrDefault(l => l.TrimEnd().EndsWith(" yt-dlp.exe") || l.TrimEnd().EndsWith("*yt-dlp.exe"));
        var expected = line?.Split(' ', '\t').FirstOrDefault(t => t.Length == 64) ?? throw new JuktoException(L("No published checksum for yt-dlp — update skipped."));
        var tmp = Path.Combine(AppInfo.UpdatedBin, "yt-dlp.exe.download");
        await DownloadAsync(baseUrl + "yt-dlp.exe", tmp, expected, progress);
        WarmYtDlp.Close();        // the one kept ready would hold the file
        try { File.Move(tmp, Path.Combine(AppInfo.UpdatedBin, "yt-dlp.exe"), true); }
        finally { WarmYtDlp.Open(); WarmYtDlp.Prepare(WarmYtDlp.Role.Analyze); }
        return L("yt-dlp updated to {0}.", tag);
    }

    public static void ResetYtDlp()
    {
        WarmYtDlp.Close();
        try { File.Delete(Path.Combine(AppInfo.UpdatedBin, "yt-dlp.exe")); } catch { }
        WarmYtDlp.Open(); WarmYtDlp.Prepare(WarmYtDlp.Role.Analyze);
    }
}
