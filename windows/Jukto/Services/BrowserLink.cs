using Microsoft.Win32;
using System.Web;

namespace Jukto.Services;

/// Links from the Jukto browser extension (browser-extension/chrome), the same as on the Mac:
///
///     jukto://download?url=<page>&mode=best|mp3&media=<stream>&title=<title>
///     jukto://open?url=<page>&media=<stream>&title=<title>
///
/// Windows starts "Jukto.exe jukto://…" (registered under HKCU\Software\Classes\jukto); a second Jukto hands
/// the link to the running one (SingleInstance) and quits. Only http(s) addresses are accepted.
public sealed record BrowserRequest(string Mode, string Page, string? Media, string? Title);

public static class BrowserLink
{
    public const string Scheme = "jukto";

    public static BrowserRequest? Parse(string link)
    {
        if (!Uri.TryCreate(link, UriKind.Absolute, out var u) || !u.Scheme.Equals(Scheme, StringComparison.OrdinalIgnoreCase)) return null;
        var q = HttpUtility.ParseQueryString(u.Query);
        string? V(string n) { var s = q[n]; return string.IsNullOrEmpty(s) ? null : s; }
        string? Web(string n)
        {
            var s = V(n);
            return s != null && Uri.TryCreate(s, UriKind.Absolute, out var w) && (w.Scheme == "http" || w.Scheme == "https") && w.Host.Length > 0 ? s : null;
        }
        var action = (u.Host.Length > 0 ? u.Host : u.AbsolutePath.Trim('/')).ToLowerInvariant();
        string mode;
        switch (action)
        {
            case "open": mode = "open"; break;
            case "download": mode = (V("mode")?.ToLowerInvariant()) is "mp3" ? "mp3" : "best"; break;
            default: return null;
        }
        var media = Web("media");
        var page = Web("url") ?? media;
        if (page == null) return null;
        var title = V("title");
        if (title is { Length: > 200 }) title = title[..200];
        return new BrowserRequest(mode, page, media, title);
    }

    /// Points jukto:// at this Jukto.exe (per user, no admin rights). Done on every start, so a moved or
    /// portable copy keeps working; the installer registers it as well.
    public static void Register()
    {
        try
        {
            using var k = Registry.CurrentUser.CreateSubKey(@"Software\Classes\jukto");
            k.SetValue("", "URL:Jukto");
            k.SetValue("URL Protocol", "");
            using (var icon = k.CreateSubKey("DefaultIcon")) icon.SetValue("", $"\"{AppInfo.ExePath}\",0");
            using var cmd = k.CreateSubKey(@"shell\open\command");
            var want = $"\"{AppInfo.ExePath}\" \"%1\"";
            if (cmd.GetValue("") as string != want) cmd.SetValue("", want);
        }
        catch { }
    }
}
