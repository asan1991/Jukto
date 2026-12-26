using System.Diagnostics;
using System.IO;
using System.Text;

namespace Jukto.Services;

/// yt-dlp kept ready for the next click (the same as WarmYTDLP.swift on the Mac).
///
/// yt-dlp is a Python program packed into one file: it unpacks itself and loads every site it knows each time it is
/// started, more than a second of waiting before it even looks at the link, twice per video (reading the page, then
/// the download). So Jukto starts one ahead of time. It loads everything, then waits for its options on its standard
/// input (`--config-locations -`); a click only has to hand them over.
///
/// A waiting yt-dlp uses no processor time. It goes away when Jukto has been in the background for a few minutes,
/// and by itself if Jukto quits (its input closes).
public static class WarmYtDlp
{
    /// What it will be used for: its priority is fixed when it starts (its inner process inherits it then).
    public enum Role { Analyze, Download }

    /// Loaded with every yt-dlp Jukto runs. Never load config files or plugins from the user's profile.
    public static readonly string[] BaseArgs = { "--ignore-config", "--no-plugin-dirs", "--no-warnings", "--encoding", "utf-8" };
    private static readonly TimeSpan IdleLimit = TimeSpan.FromMinutes(4);

    private sealed record Spare(Process Process, string Stamp);
    private static readonly object Lock = new();
    private static readonly Dictionary<Role, Spare> Spares = new();
    private static bool _keep;            // Jukto is in front: no time limit
    private static DateTime _deadline;
    private static bool _closed = true;   // until the app says Open: the command-line tests decide for themselves
    private static readonly SemaphoreSlim Starting = new(1, 1);

    // MARK: when
    public static void Open() { lock (Lock) _closed = false; }

    /// Jukto came to the front: be ready for as long as it stays there.
    public static void AppActivated() { lock (Lock) _keep = true; Prepare(Role.Analyze); }
    public static void AppDeactivated() { lock (Lock) _keep = false; Extend(); }

    private static void Extend()
    {
        lock (Lock) _deadline = DateTime.UtcNow + IdleLimit;
        _ = Task.Delay(IdleLimit + TimeSpan.FromSeconds(1)).ContinueWith(_ =>
        {
            bool idle;
            lock (Lock) idle = !_keep && DateTime.UtcNow >= _deadline;
            if (idle) DismissAll();
        });
    }

    /// Starts one for `role` unless one is waiting already. Returns at once.
    public static void Prepare(Role role, int afterMs = 0)
    {
        lock (Lock) if (_closed) return;
        Extend();
        _ = Task.Run(async () =>
        {
            if (afterMs > 0) await Task.Delay(afterMs);
            await Starting.WaitAsync();
            try { Start(role); } catch { } finally { Starting.Release(); }
        });
    }

    private static void Start(Role role)
    {
        var exe = AppInfo.YtDlp;
        if (!File.Exists(exe)) return;
        var stamp = Stamp(exe);
        Spare? old;
        lock (Lock)
        {
            if (_closed) return;
            if (Spares.TryGetValue(role, out old) && Alive(old) && old.Stamp == stamp) return;
            Spares.Remove(role);
        }
        if (old != null) Dismiss(old.Process);
        var p = ProcessRunner.Start(exe, BaseArgs.Concat(new[] { "--config-locations", "-" }), lowPriority: role == Role.Download);
        lock (Lock)
        {
            if (!_closed) { Spares[role] = new Spare(p, stamp); return; }
        }
        Dismiss(p);
    }

    /// The file it was started from: an update of yt-dlp makes a waiting one useless.
    private static string Stamp(string exe) { var f = new FileInfo(exe); return $"{exe}|{(f.Exists ? f.Length : 0)}|{f.LastWriteTimeUtc.Ticks}"; }

    private static bool Alive(Spare s) { try { return !s.Process.HasExited; } catch { return false; } }

    private static Process? Take(Role role)
    {
        Spare? s;
        lock (Lock)
        {
            if (Spares.Remove(role, out s)) { }
            else if (role == Role.Analyze) Spares.Remove(Role.Download, out s);   // still quicker than a new one
        }
        if (s == null) return null;
        if (Alive(s) && s.Stamp == Stamp(AppInfo.YtDlp)) return s.Process;
        Dismiss(s.Process);
        return null;
    }

    /// With no options it quits by itself and tidies its own files up (killing it would leave them behind).
    private static void Dismiss(Process p)
    {
        try { p.StandardInput.Close(); } catch { }
        _ = Task.Run(async () =>
        {
            try
            {
                using var cts = new CancellationTokenSource(5000);
                await p.WaitForExitAsync(cts.Token);
            }
            catch { try { p.Kill(entireProcessTree: true); } catch { } }
            p.Dispose();
        });
    }

    public static void DismissAll()
    {
        List<Process> all;
        lock (Lock) { all = Spares.Values.Select(s => s.Process).ToList(); Spares.Clear(); }
        all.ForEach(Dismiss);
    }

    /// Jukto quits, or yt-dlp.exe is about to be replaced (a running one locks the file): waits until they are gone.
    public static void Close()
    {
        List<Process> all;
        lock (Lock) { _closed = true; all = Spares.Values.Select(s => s.Process).ToList(); Spares.Clear(); }
        foreach (var p in all) try { p.StandardInput.Close(); } catch { }
        foreach (var p in all)
        {
            try { if (!p.WaitForExit(2500)) p.Kill(entireProcessTree: true); } catch { }
            p.Dispose();
        }
    }

    // MARK: run
    /// Runs yt-dlp with `args` (BaseArgs come on top): in the waiting process when there is one, else in a new one.
    public static async Task<int> RunAsync(IEnumerable<string> args, Role role, Action<string>? onOut = null, Action<string>? onErr = null,
                                           ProcessHandle? handle = null, CancellationToken ct = default)
    {
        var list = args.ToList();
        var next = role == Role.Analyze ? Role.Download : Role.Analyze;   // the page has been read: the download comes next
        try
        {
            if (Take(role) is { } p)
            {
                Prepare(next, 800);                                       // while the network is being waited for
                string? options = null;
                try
                {
                    var name = $"options-{Guid.NewGuid():N}.conf";
                    options = Path.Combine(AppInfo.TempDir, name);
                    await File.WriteAllTextAsync(options, OptionsFile(list), new UTF8Encoding(false), ct);
                    var answered = false;
                    // The path is relative to the data folder, where yt-dlp runs: its standard input is read in the
                    // system's code page, and the user's name in the full path may not fit it.
                    var line = Encoding.ASCII.GetBytes($"--config-locations '{Path.GetFileName(AppInfo.TempDir)}/{name}'\n");
                    await p.StandardInput.BaseStream.WriteAsync(line, ct);
                    await p.StandardInput.BaseStream.FlushAsync(ct);
                    p.StandardInput.Close();
                    var code = await ProcessRunner.FinishAsync(p, l => { answered = true; onOut?.Invoke(l); },
                        l => { if (!l.StartsWith("Reading options from STDIN")) onErr?.Invoke(l); }, handle, ct);
                    // 2 = yt-dlp couldn't make sense of its options. Never expected, but then a fresh start settles it.
                    if (code != 2 || answered || ct.IsCancellationRequested || handle?.IsCancelled == true) return code;
                }
                catch (IOException) { Dismiss(p); }                       // it had just died: start a new one
                finally { try { if (options != null) File.Delete(options); } catch { } }
            }
            return await ProcessRunner.RunAsync(AppInfo.YtDlp, BaseArgs.Concat(list), onOut, onErr, handle, role == Role.Download, ct);
        }
        finally { Prepare(next, 200); }
    }

    /// The options as a yt-dlp configuration file. They are split by the shell's rules, so each is quoted.
    /// "--" can't be used in it: what follows the file's options would be taken for links too.
    public static string OptionsFile(IEnumerable<string> args) =>
        "# coding: utf-8\n" + string.Join("\n", args.Where(a => a != "--").Select(a => "'" + a.Replace("'", "'\"'\"'") + "'")) + "\n";
}
