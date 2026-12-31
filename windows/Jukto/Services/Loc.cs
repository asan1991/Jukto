global using static Jukto.Services.Loc;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Jukto.Services;

/// The language of the interface. English is written in the code; Russian and Kyrgyz are in
/// Jukto/Resources/translations.json, one file for the Mac (Localization.swift) and the Windows app.
public sealed class Loc : Observable
{
    /// The code in the settings, the language's own name, and the short one for the switch at the bottom of the window.
    public static readonly (string Code, string Name, string Short)[] All = { ("en", "English", "EN"), ("ru", "Русский", "РУ"), ("ky", "Кыргызча", "КЫ") };

    private static readonly Dictionary<string, Dictionary<string, string>> Table = Read();
    private static readonly string[] SiteKeys = Table.Keys.Where(k => k.StartsWith("site:")).OrderBy(k => k, StringComparer.Ordinal).ToArray();

    public static Loc Shared { get; } = new();

    private string _language = Known(Settings.Current.Language) ?? OfSystem();
    public string Language { get => _language; private set => Set(ref _language, value); }
    public static CultureInfo Culture => CultureInfo.GetCultureInfo(Shared._language);

    public static void Choose(string code)
    {
        if (Known(code) == null || code == Shared.Language) return;
        Settings.Current.Language = code;
        Settings.Current.Save();
        Shared.Language = code;
    }

    private static string? Known(string? code) => All.Any(l => l.Code == code) ? code : null;
    /// The language of Windows, when Jukto speaks it.
    private static string OfSystem() => Known(CultureInfo.CurrentUICulture.TwoLetterISOLanguageName) ?? "en";

    private static Dictionary<string, Dictionary<string, string>> Read()
    {
        try
        {
            using var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("translations.json");
            return s == null ? new() : JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, string>>>(s) ?? new();
        }
        catch { return new(); }
    }

    /// The text in the chosen language: L("Save to {0}", folder). The key is the English text; "Cancel|dialog" tells
    /// apart two meanings of one English word.
    public static string L(string key, params object?[] args)
    {
        Table.TryGetValue(key, out var row);
        string? s = null;
        if (row != null && !row.TryGetValue(Shared._language, out s)) row.TryGetValue("en", out s);
        return Fill(s ?? key.Split('|')[0], args);
    }

    private static string Fill(string s, object?[] args) => args.Length == 0 ? s
        : Regex.Replace(s, @"\{(\d+)\}", m => int.Parse(m.Groups[1].Value) is var i && i < args.Length ? args[i]?.ToString() ?? "" : m.Value);

    /// Sites answer in English (through yt-dlp). The common answers are shown translated; Jukto itself keeps and
    /// reads the English text, so this is only for showing.
    public static string SiteError(string raw)
    {
        if (Shared._language == "en") return raw;
        var parts = raw.Split("\n\n", 2);
        var low = parts[0].ToLowerInvariant();
        foreach (var key in SiteKeys)
            foreach (var marker in key["site:00:".Length..].Split('|'))
            {
                var at = low.IndexOf(marker, StringComparison.Ordinal);
                if (at < 0 || !Table[key].TryGetValue(Shared._language, out var s)) continue;
                if (s.Contains("{0}"))
                {
                    if (Time(low[(at + marker.Length)..]) is not { } t) return raw;
                    s = Fill(s, new object?[] { t });
                }
                return parts.Length > 1 ? s + "\n\n" + parts[1] : s;
            }
        return raw;
    }

    /// "2 hours." → "2 ч"
    private static string? Time(string s)
    {
        var m = Regex.Match(s, @"^\s*(\d+) (minute|hour|day)");
        if (!m.Success) return null;
        return L(m.Groups[2].Value switch { "minute" => "{0} min", "hour" => "{0} h", _ => "{0} d" }, m.Groups[1].Value);
    }

    [DllImport("icu.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int uloc_getDisplayName([MarshalAs(UnmanagedType.LPStr)] string locale, [MarshalAs(UnmanagedType.LPStr)] string shownIn,
                                                  [Out] char[] result, int size, out int error);

    /// "ru" → "Russian", "Русский", "Орусча". (CultureInfo.DisplayName keeps to the first language it was asked in.)
    public static string LanguageName(string code)
    {
        if (Shared._language != "en")
            try
            {
                var buf = new char[128];
                var n = uloc_getDisplayName(code, Shared._language, buf, buf.Length, out var error);
                if (error <= 0 && n is > 0 and <= 128 && new string(buf, 0, n) is var name && name != code) return char.ToUpper(name[0], Culture) + name[1..];
            }
            catch { }        // before Windows 10 1903
        try { return CultureInfo.GetCultureInfo(code).EnglishName is { Length: > 0 } n && !n.StartsWith("Unknown") ? n : code; }
        catch { return code; }
    }
}
