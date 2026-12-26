using System.IO;
using System.Reflection;

namespace Jukto.Services;

/// Names, places and versions. The install folder holds Jukto.exe, the .NET runtime, bin\ (yt-dlp, ffmpeg, ffprobe,
/// deno) and chrome\ (the browser extension). Everything Jukto writes lives in %LOCALAPPDATA%\Jukto.
public static class AppInfo
{
    public const string Name = "Jukto";
    public const string Author = "@asan_djantaliev";
    public const string Repo = "asan1991/Jukto";
    public const string GitHubUrl = "https://github.com/asan1991/Jukto";
    public const string TelegramUrl = "https://t.me/jukto_app";
    public const string UsdtAddress = "0x0d9ecd06aad863aef47fc29017b74be2b3791a8f";
    public const string MBankLabel = "Асан. Д.";
    public const int MaxConcurrentDownloads = 2;
    public const int MaxDownloadThreads = 30;
    public const int DefaultDownloadThreads = 16;

    public static string Version { get; } = ReadVersion();

    private static string ReadVersion()
    {
        var info = Assembly.GetExecutingAssembly().GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion;
        if (string.IsNullOrEmpty(info)) return "0.0.0";
        var plus = info.IndexOf('+');
        return plus >= 0 ? info[..plus] : info;
    }

    public static string UserAgent => $"Jukto/{Version} (Windows)";

    /// Folder of Jukto.exe.
    public static string InstallDir { get; } = AppContext.BaseDirectory.TrimEnd('\\', '/');
    public static string ExePath => Path.Combine(InstallDir, "Jukto.exe");
    public static string BundledBin => Path.Combine(InstallDir, "bin");

    public static string DataDir
    {
        get
        {
            var d = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Jukto");
            Directory.CreateDirectory(d);
            return d;
        }
    }

    /// Short-lived files (saved analyses, options) and, in run\, where the tools unpack themselves.
    public static string TempDir { get { var d = Path.Combine(DataDir, "tmp"); Directory.CreateDirectory(d); return d; } }
    public static string RunDir { get { var d = Path.Combine(TempDir, "run"); Directory.CreateDirectory(d); return d; } }

    /// yt-dlp updated from Settings goes here, not into the install folder: the bundled tools stay byte-for-byte
    /// the released ones, which is what lets an app update be a small patch.
    public static string UpdatedBin
    {
        get { var d = Path.Combine(DataDir, "bin"); Directory.CreateDirectory(d); return d; }
    }

    public static string Tool(string name)
    {
        var updated = Path.Combine(UpdatedBin, name + ".exe");
        if (name == "yt-dlp" && File.Exists(updated)) return updated;
        return Path.Combine(BundledBin, name + ".exe");
    }

    public static string YtDlp => Tool("yt-dlp");
    public static string FFmpeg => Tool("ffmpeg");

    public static string WindowsVersion
    {
        get
        {
            try
            {
                using var k = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion");
                var build = Environment.OSVersion.Version.Build;
                var name = build >= 22000 ? "Windows 11" : "Windows 10";
                var disp = k?.GetValue("DisplayVersion") as string;
                return $"{name} {disp} (build {build}.{k?.GetValue("UBR")})".Replace("  ", " ");
            }
            catch { return Environment.OSVersion.VersionString; }
        }
    }
}
