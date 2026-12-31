using System.Collections.ObjectModel;
using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows.Media.Imaging;

namespace Jukto.Services;

/// What was saved before: %LOCALAPPDATA%\Jukto\history.json (as in the Mac app).
public sealed class HistoryEntry : Observable
{
    public string Title { get; set; } = "";
    public Platform Platform { get; set; }
    public string Path { get; set; } = "";
    public DateTime Date { get; set; }
    public string? Thumbnail { get; set; }
    public string Format { get; set; } = "";
    public string? SourceUrl { get; set; }

    [JsonIgnore] public bool Exists => File.Exists(Path);
    [JsonIgnore] public string Details => $"{Platform.DisplayName()}  ·  {Format}" + (Exists ? "" : "  ·  " + L("moved or deleted"));
    private BitmapSource? _cover;
    private bool _coverAsked;
    /// The small cover, loaded when the row is first shown.
    [JsonIgnore] public BitmapSource? Cover { get { if (!_coverAsked) { _coverAsked = true; _ = LoadCover(); } return _cover; } }
    private async Task LoadCover() { _cover = await Pictures.FirstAsync(Pictures.Covers(Thumbnail, SourceUrl), 160); Raise(nameof(Cover)); }
    [JsonIgnore] public string When => Date.ToString("d MMM, HH:mm", Loc.Shared.Language == "en" ? System.Globalization.CultureInfo.InvariantCulture : Culture);
    public void LanguageChanged() { Raise(nameof(Details)); Raise(nameof(When)); }
}

public sealed class History
{
    public static History Shared { get; } = new();
    public ObservableCollection<HistoryEntry> Entries { get; } = new();
    private const int Limit = 500;

    private History() { foreach (var e in JsonFile.Load<List<HistoryEntry>>("history.json") ?? new()) Entries.Add(e); }

    public void Add(HistoryEntry e)
    {
        Entries.Insert(0, e);
        while (Entries.Count > Limit) Entries.RemoveAt(Entries.Count - 1);
        Save();
    }
    public void Remove(HistoryEntry e) { Entries.Remove(e); Save(); }
    public void Clear() { Entries.Clear(); Save(); }
    private void Save() => JsonFile.Save("history.json", Entries.ToList());
}

/// Downloads that were not finished when Jukto closed: the next start continues them from the partial file
/// (as in the Mac app, PendingStore.swift).
public sealed class PendingJob
{
    public VideoMetadata Metadata { get; set; } = new();
    public DownloadOptions Options { get; set; } = new();
    public string Directory { get; set; } = "";
    public string Stamp { get; set; } = "";
}

public static class Pending
{
    private static readonly List<PendingJob> Jobs = JsonFile.Load<List<PendingJob>>("pending.json") ?? new();
    public static IReadOnlyList<PendingJob> All => Jobs.ToList();

    /// (Not for a stream the browser saw the page play: its address is only good for a while.)
    public static void Add(DownloadItem i)
    {
        if (i.Metadata.Sniffed) return;
        Jobs.RemoveAll(j => j.Stamp == i.Stamp && j.Metadata.OriginalUrl == i.Metadata.OriginalUrl);
        Jobs.Add(new PendingJob { Metadata = i.Metadata, Options = i.Options, Directory = i.Directory, Stamp = i.Stamp });
        Save();
    }
    public static void Remove(DownloadItem i)
    {
        if (Jobs.RemoveAll(j => j.Stamp == i.Stamp && j.Metadata.OriginalUrl == i.Metadata.OriginalUrl) > 0) Save();
    }
    private static void Save() => JsonFile.Save("pending.json", Jobs);
}

/// Small lists in Jukto's data folder, written whole and put in place in one step.
internal static class JsonFile
{
    private static readonly JsonSerializerOptions Json = new() { WriteIndented = true, Converters = { new JsonStringEnumConverter() } };
    public static T? Load<T>(string name) where T : class
    {
        try { var f = Path.Combine(AppInfo.DataDir, name); return File.Exists(f) ? JsonSerializer.Deserialize<T>(File.ReadAllText(f), Json) : null; }
        catch { return null; }
    }
    public static void Save<T>(string name, T value)
    {
        if (App.IsPreview) return;
        try
        {
            var f = Path.Combine(AppInfo.DataDir, name);
            File.WriteAllText(f + ".tmp", JsonSerializer.Serialize(value, Json));
            File.Move(f + ".tmp", f, true);
        }
        catch { }
    }
}
