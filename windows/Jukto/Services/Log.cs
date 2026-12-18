using System.IO;

namespace Jukto.Services;

/// A short private log of what Jukto did (no links, no file names), attached to problem reports only when the
/// person presses Send. Kept in %LOCALAPPDATA%\Jukto\events.log, last ~300 lines.
public static class Log
{
    private static readonly object Lock = new();
    private static string FilePath => Path.Combine(AppInfo.DataDir, "events.log");

    public static void Record(string area, string text)
    {
        try
        {
            lock (Lock)
            {
                var line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} [{area}] {Redact(text)}";
                File.AppendAllLines(FilePath, new[] { line });
                var all = File.ReadAllLines(FilePath);
                if (all.Length > 400) File.WriteAllLines(FilePath, all[^300..]);
            }
        }
        catch { }
    }

    public static string Recent(int max = 120)
    {
        try { lock (Lock) return File.Exists(FilePath) ? string.Join("\n", File.ReadAllLines(FilePath).TakeLast(max)) : ""; }
        catch { return ""; }
    }

    /// Links and user folder names are not kept.
    public static string Redact(string s)
    {
        s = System.Text.RegularExpressions.Regex.Replace(s, @"https?://\S+", "<link>");
        var user = Environment.UserName;
        if (!string.IsNullOrEmpty(user)) s = s.Replace(user, "<user>", StringComparison.OrdinalIgnoreCase);
        return s;
    }
}
