using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Media.Imaging;

namespace Jukto.Services;

public abstract class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;
    protected void Raise([CallerMemberName] string? name = null) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    protected bool Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return false;
        field = value; Raise(name); return true;
    }
}

public enum DownloadState { Preparing, Queued, Downloading, Done, Failed, Cancelled }

public sealed class DownloadItem : Observable
{
    public VideoMetadata Metadata { get; }
    public DownloadOptions Options { get; }
    public string Directory { get; }
    /// Fixed per download, so a retry or a restart continues the same partial file.
    public string Stamp { get; }
    public ProcessHandle Handle { get; private set; } = new();

    public DownloadItem(VideoMetadata m, DownloadOptions o, string dir, string? stamp = null) { Metadata = m; Options = o; Directory = dir; Stamp = stamp ?? YtDlp.MakeStamp(); }

    public string Title => Metadata.Title;

    private BitmapSource? _cover;
    private bool _coverAsked;
    /// The small cover in the list, loaded when the row is first shown.
    public BitmapSource? Cover
    {
        get { if (!_coverAsked) { _coverAsked = true; _ = LoadCover(); } return _cover; }
    }
    private async Task LoadCover() { _cover = await Pictures.FirstAsync(Pictures.Covers(Metadata.Thumbnail, Metadata.OriginalUrl), 160); Raise(nameof(Cover)); }

    public void ResetForRetry()
    {
        Handle = new ProcessHandle();
        _hasFraction = false; Progress = 0; Detail = ""; Error = null; FilePath = null; SavedBytes = null;
        State = DownloadState.Queued;
    }

    private DownloadState _state = DownloadState.Queued;
    public DownloadState State
    {
        get => _state;
        set { if (Set(ref _state, value)) { Raise(nameof(IsActive)); Raise(nameof(IsDone)); Raise(nameof(IsFailed)); Raise(nameof(IsStopped)); Raise(nameof(StatusText)); Raise(nameof(Problem)); Raise(nameof(Indeterminate)); } }
    }
    public bool IsActive => State is DownloadState.Preparing or DownloadState.Queued or DownloadState.Downloading;
    public bool IsDone => State == DownloadState.Done;
    public bool IsFailed => State is DownloadState.Failed;
    /// Failed or cancelled: it can be tried again.
    public bool IsStopped => State is DownloadState.Failed or DownloadState.Cancelled;
    public string Problem => State == DownloadState.Failed ? SiteError(Error ?? L("Failed")).Split('\n')[0] : "";

    private double _progress;
    public double Progress { get => _progress; set { if (Set(ref _progress, value)) Raise(nameof(Indeterminate)); } }
    private bool _hasFraction;
    public bool Indeterminate => State == DownloadState.Preparing || (State == DownloadState.Downloading && !_hasFraction);

    private string _detail = "";
    public string Detail { get => _detail; set { if (Set(ref _detail, value)) Raise(nameof(StatusText)); } }

    public string? FilePath { get; set; }
    public string? Error { get; set; }
    public long? SavedBytes { get; set; }

    public string StatusText => State switch
    {
        DownloadState.Preparing => string.IsNullOrEmpty(Detail) ? L("Reading the page") : Detail,
        DownloadState.Queued => L("Waiting"),
        DownloadState.Downloading => string.IsNullOrEmpty(Detail) ? L("Starting") : Detail,
        DownloadState.Done => L("Saved") + (SavedBytes is { } b ? " · " + Format.Size(b) : ""),
        DownloadState.Failed => L("Failed"),
        _ => L("Cancelled"),
    };

    public void LanguageChanged() { Raise(nameof(StatusText)); Raise(nameof(Problem)); }

    public void Apply(ProgressUpdate u)
    {
        if (u.Fraction is { } f) { _hasFraction = true; Progress = f; }
        // percent (or, when the total is unknown, the size so far) · speed · time left: always something to show
        var parts = new[] { u.Phase, u.Fraction is { } p ? $"{p * 100:0}%" : u.Size, u.Speed, string.IsNullOrEmpty(u.Eta) ? null : L("{0} left", u.Eta) }
            .Where(s => !string.IsNullOrEmpty(s));
        if (string.Join(" · ", parts) is { Length: > 0 } text) Detail = text;
        Raise(nameof(Indeterminate));
    }
}

/// Runs downloads, at most two at once, in the order they were added.
public sealed class DownloadManager : Observable
{
    public static DownloadManager Shared { get; } = new();
    public ObservableCollection<DownloadItem> Items { get; } = new();
    public event Action<DownloadItem>? Finished;

    public int ActiveCount => Items.Count(i => i.IsActive);
    public bool HasItems => Items.Count > 0;

    private DownloadManager() { Items.CollectionChanged += (_, _) => { Raise(nameof(HasItems)); Raise(nameof(ActiveCount)); }; }

    public DownloadItem Enqueue(VideoMetadata m, DownloadOptions o, string dir)
    {
        var item = new DownloadItem(m, o, dir);
        Items.Insert(0, item);
        Pending.Add(item);
        Pump();
        return item;
    }

    public void Retry(DownloadItem item)
    {
        item.ResetForRetry();
        Pending.Add(item);
        Pump();
    }

    /// On launch: continue what was not finished last time (yt-dlp carries on from the partial file), or list it
    /// as interrupted when that is turned off in Settings.
    public void ResumePending()
    {
        foreach (var j in Pending.All)
        {
            var item = new DownloadItem(j.Metadata, j.Options, j.Directory, j.Stamp);
            Items.Insert(0, item);
            if (!Settings.Current.ResumeOnLaunch) { item.Error = L("Interrupted. Press Try again to continue."); item.State = DownloadState.Failed; }
        }
        Pump();
    }

    /// Jukto closes: running downloads stop, but stay on the list for the next start.
    public bool Closing { get; private set; }
    public void PrepareForQuit()
    {
        Closing = true;
        foreach (var i in Items.Where(i => i.IsActive).ToList()) i.Handle.Cancel();
    }

    /// A row shown at once while the browser extension's page is still being read.
    public DownloadItem ShowPreparing(VideoMetadata m, DownloadOptions o, string dir, string note)
    {
        var item = new DownloadItem(m, o, dir) { State = DownloadState.Preparing, Detail = note };
        Items.Insert(0, item);
        return item;
    }

    public void Remove(DownloadItem item) { Items.Remove(item); Pending.Remove(item); Raise(nameof(ActiveCount)); }

    public void Cancel(DownloadItem item)
    {
        item.Handle.Cancel();
        if (item.State is DownloadState.Queued or DownloadState.Preparing) item.State = DownloadState.Cancelled;
        Pending.Remove(item);
        Pump();
    }

    public void ClearFinished()
    {
        foreach (var i in Items.Where(i => !i.IsActive).ToList()) { Items.Remove(i); Pending.Remove(i); }
    }

    private void Pump()
    {
        var running = Items.Count(i => i.State == DownloadState.Downloading);
        foreach (var item in Items.Reverse().Where(i => i.State == DownloadState.Queued).ToList())
        {
            if (running >= AppInfo.MaxConcurrentDownloads) break;
            running++;
            _ = Run(item);
        }
        Raise(nameof(ActiveCount));
    }

    private async Task Run(DownloadItem item)
    {
        item.State = DownloadState.Downloading;
        var ui = Application.Current.Dispatcher;
        try
        {
            var path = await Task.Run(() => YtDlp.DownloadAsync(item.Metadata, item.Options, item.Directory, item.Stamp, item.Handle,
                u => ui.BeginInvoke(() => item.Apply(u))));
            item.FilePath = path;
            try { item.SavedBytes = new FileInfo(path).Length; } catch { }
            item.Progress = 1;
            item.State = DownloadState.Done;
            Pending.Remove(item);
            History.Shared.Add(new HistoryEntry
            {
                Title = item.Title, Platform = item.Metadata.Platform, Path = path, Date = DateTime.Now, Thumbnail = item.Metadata.Thumbnail,
                Format = Path.GetExtension(path).TrimStart('.').ToUpperInvariant(), SourceUrl = item.Metadata.OriginalUrl,
            });
            Log.Record("download", $"done: {item.Metadata.Platform.DisplayName()} {item.Options.Summary}");
            if (Settings.Current.OpenFolderWhenDone) ShowInExplorer(path);
        }
        catch (OperationCanceledException) { item.State = DownloadState.Cancelled; }
        catch (Exception e)
        {
            if (Closing) return;
            if (item.Handle.IsCancelled) item.State = DownloadState.Cancelled;
            else
            {
                item.Error = e.Message;
                item.State = DownloadState.Failed;
                Log.Record("download", "failed: " + e.Message);
            }
        }
        Finished?.Invoke(item);
        Pump();
    }

    public static void ShowInExplorer(string path)
    {
        try
        {
            if (File.Exists(path)) Process.Start("explorer.exe", $"/select,\"{path}\"");
            else if (System.IO.Directory.Exists(path)) Process.Start("explorer.exe", $"\"{path}\"");
        }
        catch { }
    }

    public static void Open(string path)
    {
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); } catch { }
    }
}
