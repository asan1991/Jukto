using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Threading;
using Jukto.Services;
using Jukto.Views;

namespace Jukto;

/// Under the options: what is being saved, what was saved before, and the last line of the window
/// (ShelfView.swift in the Mac app).
public partial class MainWindow
{
    private void Shelf_Checked(object sender, RoutedEventArgs e) => RefreshShelf();

    private void RefreshShelf()
    {
        if (!_ready) return;
        var history = HistoryTab.IsChecked == true;
        var items = DownloadManager.Shared.Items;
        var count = history ? History.Shared.Entries.Count : items.Count;
        ShelfEmpty.Text = history ? L("Finished downloads are kept here.") : L("What you download appears here.");
        ShelfEmpty.Visibility = count == 0 ? Visibility.Visible : Visibility.Collapsed;
        DownloadList.Visibility = !history && count > 0 ? Visibility.Visible : Visibility.Collapsed;
        HistoryList.Visibility = history && count > 0 ? Visibility.Visible : Visibility.Collapsed;
        ClearListText.Text = history ? L("Clear history") : L("Clear finished");
        ClearListButton.Visibility = history ? (count > 0 ? Visibility.Visible : Visibility.Collapsed)
                                             : items.Any(i => !i.IsActive) ? Visibility.Visible : Visibility.Collapsed;
        if (items.Any(i => i.IsActive) && !_taskbarTimer.IsEnabled) { _taskbarTimer.Tick -= TaskbarTick; _taskbarTimer.Tick += TaskbarTick; _taskbarTimer.Start(); }
        TaskbarTick(null, EventArgs.Empty);
    }

    private void ClearList_Click(object sender, RoutedEventArgs e)
    {
        if (HistoryTab.IsChecked == true) History.Shared.Clear(); else DownloadManager.Shared.ClearFinished();
        RefreshShelf();
    }

    /// Downloads started from the browser don't bring the window up, so their progress shows on Jukto's taskbar button.
    private readonly DispatcherTimer _taskbarTimer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private void TaskbarTick(object? sender, EventArgs e)
    {
        var active = DownloadManager.Shared.Items.Where(i => i.IsActive).ToList();
        if (active.Count == 0)
        {
            _taskbarTimer.Stop();
            Taskbar.ProgressState = System.Windows.Shell.TaskbarItemProgressState.None;
            return;
        }
        var known = active.Where(i => !i.Indeterminate).ToList();
        if (known.Count == 0) { Taskbar.ProgressState = System.Windows.Shell.TaskbarItemProgressState.Indeterminate; return; }
        Taskbar.ProgressState = System.Windows.Shell.TaskbarItemProgressState.Normal;
        Taskbar.ProgressValue = known.Average(i => i.Progress);
    }

    // MARK: rows
    private static DownloadItem? Row(object sender) => (sender as FrameworkElement)?.DataContext as DownloadItem;
    private void Row_MouseDown(object sender, MouseButtonEventArgs e) { if (e.ClickCount == 2 && Row(sender) is { IsDone: true, FilePath: { } p }) DownloadManager.Open(p); }
    private void RowOpen_Click(object sender, RoutedEventArgs e) { if (Row(sender)?.FilePath is { } p) DownloadManager.Open(p); }
    private void RowShow_Click(object sender, RoutedEventArgs e) { if (Row(sender)?.FilePath is { } p) DownloadManager.ShowInExplorer(p); }
    private void RowPage_Click(object sender, RoutedEventArgs e) => OpenPage(Row(sender)?.Metadata.OriginalUrl);
    private void RowCancel_Click(object sender, RoutedEventArgs e) { if (Row(sender) is { } r) { DownloadManager.Shared.Cancel(r); RefreshShelf(); } }
    private void RowRetry_Click(object sender, RoutedEventArgs e) { if (Row(sender) is { } r) { DownloadManager.Shared.Retry(r); RefreshShelf(); } }
    private void RowRemove_Click(object sender, RoutedEventArgs e)
    {
        if (Row(sender) is not { } r) return;
        if (r.IsActive) DownloadManager.Shared.Cancel(r);
        DownloadManager.Shared.Remove(r);
    }

    private static HistoryEntry? Past(object sender) => (sender as FrameworkElement)?.DataContext as HistoryEntry;
    private void History_MouseDown(object sender, MouseButtonEventArgs e) { if (e.ClickCount == 2 && Past(sender) is { Exists: true } h) DownloadManager.Open(h.Path); }
    private void HistoryShow_Click(object sender, RoutedEventArgs e) { if (Past(sender) is { } h) DownloadManager.ShowInExplorer(h.Path); }
    private void HistoryRemove_Click(object sender, RoutedEventArgs e) { if (Past(sender) is { } h) History.Shared.Remove(h); }
    private void HistoryPage_Click(object sender, RoutedEventArgs e) => OpenPage(Past(sender)?.SourceUrl);

    private void OpenPage(string? url)
    {
        if (string.IsNullOrEmpty(url)) return;
        _lastClipboard = url;             // the copied link is not a new one to read
        try { Clipboard.SetText(url); } catch { }
        Ui.OpenUrl(url);
    }

    // MARK: the last line
    private void UpdateFolderText()
    {
        var d = Settings.Current.SaveDirectory;
        FolderText.Text = Path.GetFileName(d.TrimEnd('\\')) is { Length: > 0 } n ? n : d;
        FolderButton.ToolTip = L("Files are saved to {0}. Click to choose another folder.", d);
    }

    private void Folder_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new Microsoft.Win32.OpenFolderDialog { Title = L("Save downloads to"), InitialDirectory = Settings.Current.SaveDirectory };
        if (dlg.ShowDialog(this) != true) return;
        Settings.Current.SaveDirectory = dlg.FolderName;
        Settings.Current.Save();
        UpdateFolderText();
        RefreshOptions();
    }

    private void AddToChrome_Click(object sender, RoutedEventArgs e) => Dialog.Info(this, L("Jukto for Chrome"), ChromeExtension.Install());
    private void Author_Click(object sender, RoutedEventArgs e) => Ui.OpenUrl(AppInfo.TelegramUrl);

    private void ShowThemeIcon() => ThemeButton.Content = App.IsDark ? "\uE708" : "\uE706";
    private void Theme_Click(object sender, RoutedEventArgs e)
    {
        Settings.Current.Appearance = App.IsDark ? "light" : "dark";
        Settings.Current.Save();
        App.ApplyTheme(Settings.Current.Appearance);
        ShowThemeIcon();
        Strip.InvalidateVisual();
    }

    private void Settings_Click(object sender, RoutedEventArgs e)
    {
        new SettingsWindow { Owner = this }.ShowDialog();
        UpdateFolderText();
        ShowThemeIcon();
        Strip.InvalidateVisual();
        RefreshOptions();
        _ = RefreshToolVersion();
    }

    private async Task RefreshToolVersion()
    {
        var v = await YtDlp.VersionAsync();
        ToolText.Text = v != null ? $"yt-dlp {v}" : L("yt-dlp missing");
    }

    private async void Tool_Click(object sender, RoutedEventArgs e)
    {
        ToolButton.IsEnabled = false;
        ToolText.Text = L("Checking…");
        try
        {
            var message = await Updater.UpdateYtDlpAsync(new Progress<double>(p => ToolText.Text = $"yt-dlp {p * 100:0}%"));
            await RefreshToolVersion();
            Say(message);
        }
        catch (Exception ex) { await RefreshToolVersion(); Say(L("Couldn't update yt-dlp: {0}", ex.Message)); }
        finally { ToolButton.IsEnabled = true; }
    }
}
