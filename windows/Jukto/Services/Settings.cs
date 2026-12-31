using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Jukto.Services;

/// Jukto's settings, kept in %LOCALAPPDATA%\Jukto\settings.json.
public sealed class Settings
{
    public string SaveDirectory { get; set; } = DefaultSaveDirectory();
    public string Format { get; set; } = "mp4";           // mp4 | webm | mp3
    public string Resolution { get; set; } = "best";      // best, or the largest size wanted: 2160, 1080 …
    public string Appearance { get; set; } = "dark";      // dark | light
    public string? Language { get; set; }                 // en | ru | ky; null = as in Windows
    public int DownloadThreads { get; set; } = AppInfo.DefaultDownloadThreads;
    public bool WatchClipboard { get; set; } = true;
    public bool CheckUpdatesInBackground { get; set; } = false;   // the user's choice on the Mac too: no network of its own
    public string ChromeExtensionLook { get; set; } = "glass";    // glass | light | tab
    public bool OpenFolderWhenDone { get; set; } = false;
    public bool ResumeOnLaunch { get; set; } = true;              // continue downloads that weren't finished
    /// Secret shared with the browser extension for the local bridge (Bridge.cs).
    public string? BridgeToken { get; set; }
    /// The Jukto that ran last: a newer one comes with its own yt-dlp, so an older one updated from Settings goes away.
    public string? LastVersion { get; set; }
    public double WindowWidth { get; set; } = 1024;
    public double WindowHeight { get; set; } = 744;

    [JsonIgnore] public int Threads => Math.Clamp(DownloadThreads <= 0 ? AppInfo.DefaultDownloadThreads : DownloadThreads, 1, AppInfo.MaxDownloadThreads);

    public static Settings Current { get; private set; } = Load();

    private static string FilePath => Path.Combine(AppInfo.DataDir, "settings.json");
    private static readonly JsonSerializerOptions Json = new() { WriteIndented = true };

    public static string DefaultSaveDirectory()
    {
        var downloads = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
        return Directory.Exists(downloads) ? downloads : Environment.GetFolderPath(Environment.SpecialFolder.MyVideos);
    }

    private static Settings Load()
    {
        try
        {
            if (File.Exists(FilePath))
                return JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new Settings();
        }
        catch { }
        return new Settings();
    }

    public void Save()
    {
        if (App.IsPreview) return;
        try
        {
            var tmp = FilePath + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(this, Json));
            File.Move(tmp, FilePath, true);
        }
        catch { }
    }
}
