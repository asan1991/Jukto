namespace Jukto.Services;

public enum Platform { YouTube, X, Instagram, TikTok, Reddit, Vimeo, Web }

public static class PlatformInfo
{
    public static Platform Detect(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var u)) return Platform.Web;
        var host = u.Host.ToLowerInvariant();
        bool M(string d) => host == d || host.EndsWith("." + d);
        if (M("youtube.com") || M("youtu.be") || M("youtube-nocookie.com")) return Platform.YouTube;
        if (M("twitter.com") || M("x.com") || M("fxtwitter.com") || M("vxtwitter.com")) return Platform.X;
        if (M("instagram.com")) return Platform.Instagram;
        if (M("tiktok.com")) return Platform.TikTok;
        if (M("reddit.com") || M("redd.it")) return Platform.Reddit;
        if (M("vimeo.com")) return Platform.Vimeo;
        return Platform.Web;
    }

    public static string DisplayName(this Platform p) => p switch
    {
        Platform.YouTube => "YouTube",
        Platform.X => "X",
        Platform.Instagram => "Instagram",
        Platform.TikTok => "TikTok",
        Platform.Reddit => "Reddit",
        Platform.Vimeo => "Vimeo",
        _ => L("Web"),
    };

    /// Pill colour (the Mac app's palette: coral, rosewood, lavender, bronze).
    public static string Tint(this Platform p) => p switch
    {
        Platform.YouTube => "#FF6B6B",
        Platform.X => "#0A84FF",
        Platform.Instagram => "#E0607E",
        Platform.TikTok => "#A78BFA",
        Platform.Reddit => "#D08C4F",
        Platform.Vimeo => "#3EC6FF",
        _ => "#8E8E93",
    };

    private static readonly string[] AuthMarkers =
    {
        "login required", "log in", "sign in", "logged in", "private video", "confirm your age",
        "age-restricted", "age restricted", "rate-limit reached", "not granting access",
        "empty media response", "restricted video", "requires authentication", "use --cookies",
        "members-only", "this content may be inappropriate",
    };

    public static bool LooksLikeAuthError(string text)
    {
        var l = text.ToLowerInvariant();
        return AuthMarkers.Any(l.Contains);
    }
}
