using Microsoft.Win32;
using System.Diagnostics;
using System.IO;

namespace Jukto.Services;

/// "Add to Chrome": Chrome installs extensions by itself only from its Web Store, so (as on the Mac) Jukto copies the
/// bundled extension (install folder\chrome) to %LOCALAPPDATA%\Jukto\Jukto Chrome Extension, opens Chrome's
/// Extensions page and the folder, and explains the last two clicks (Developer mode → Load unpacked).
public static class ChromeExtension
{
    public static readonly (string Key, string Title)[] Looks = { ("glass", "Glass (dark)"), ("light", "Light"), ("tab", "Tab") };

    public static string Bundled => Path.Combine(AppInfo.InstallDir, "chrome");
    public static string InstallFolder => Path.Combine(AppInfo.DataDir, "Jukto Chrome Extension");

    /// The extension reads jukto-settings.json from its own folder: that is how the look chosen in Settings reaches it.
    public static void WriteSettings()
    {
        try
        {
            if (!Directory.Exists(InstallFolder)) return;
            // the tag's look, and the token + port of Jukto's local bridge (Bridge.cs)
            var o = new System.Text.Json.Nodes.JsonObject { ["buttonStyle"] = Settings.Current.ChromeExtensionLook, ["token"] = Bridge.Token };
            if (Bridge.Port is { } p) o["port"] = p;
            File.WriteAllText(Path.Combine(InstallFolder, "jukto-settings.json"), o.ToJsonString() + "\n");
        }
        catch { }
    }

    /// Keeps the installed copy current after a Jukto update (Chrome reads the files from disk; a reload picks them up).
    public static void RefreshIfInstalled()
    {
        if (Directory.Exists(InstallFolder) && Directory.Exists(Bundled)) { Copy(); }
    }

    private static bool Copy()
    {
        if (!Directory.Exists(Bundled)) return false;
        try
        {
            foreach (var src in Directory.EnumerateFiles(Bundled, "*", SearchOption.AllDirectories))
            {
                var dest = Path.Combine(InstallFolder, Path.GetRelativePath(Bundled, src));
                Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                File.Copy(src, dest, true);
            }
            WriteSettings();
            return true;
        }
        catch { return false; }
    }

    /// Chrome, else Edge / Brave (all Chromium: the same "Load unpacked").
    public static (string exe, string name)? FindBrowser()
    {
        foreach (var (exe, name) in new[] { ("chrome.exe", "Chrome"), ("msedge.exe", "Edge"), ("brave.exe", "Brave") })
        {
            foreach (var root in new[] { Registry.CurrentUser, Registry.LocalMachine })
            {
                try
                {
                    using var k = root.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\" + exe);
                    if (k?.GetValue("") is string p && File.Exists(p.Trim('"'))) return (p.Trim('"'), name);
                }
                catch { }
            }
        }
        return null;
    }

    /// Returns the text to show the person afterwards.
    public static string Install()
    {
        if (!Copy()) return "The extension files are missing from this copy of Jukto. Please reinstall Jukto.";
        var browser = FindBrowser();
        try { Process.Start("explorer.exe", $"\"{InstallFolder}\""); } catch { }
        if (browser is { } b)
        {
            var page = b.name == "Edge" ? "edge://extensions" : "chrome://extensions";
            try { Process.Start(new ProcessStartInfo(b.exe, page) { UseShellExecute = false }); } catch { }
            return $"{b.name} is open on its Extensions page, and the Jukto extension folder is open in Explorer.\n\n" +
                   "1. Turn on \"Developer mode\" (top right).\n" +
                   "2. Click \"Load unpacked\" and choose the folder \"Jukto Chrome Extension\" — or drag that folder onto the page.\n\n" +
                   "Then a Jukto tag appears over every video that plays: one click downloads it.";
        }
        return "Chrome isn't installed. The Jukto extension folder is open in Explorer: in any Chromium browser open the Extensions page, " +
               "turn on Developer mode and choose \"Load unpacked\" with that folder.";
    }
}
