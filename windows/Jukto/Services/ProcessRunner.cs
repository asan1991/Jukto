using System.Diagnostics;
using System.IO;
using System.Text;

namespace Jukto.Services;

/// Lets a running download be stopped (the whole process tree: yt-dlp, its ffmpeg and deno).
public sealed class ProcessHandle
{
    private Process? _current;
    private readonly object _lock = new();
    public bool IsCancelled { get; private set; }

    internal void Attach(Process p) { lock (_lock) { _current = p; if (IsCancelled) Kill(p); } }
    internal void Detach() { lock (_lock) _current = null; }

    public void Cancel() { lock (_lock) { IsCancelled = true; if (_current != null) Kill(_current); } }

    /// Stops only the attempt running now (the download then goes on with its next way of fetching).
    public void StopCurrent() { lock (_lock) { if (_current != null) Kill(_current); } }

    private static void Kill(Process p) { try { if (!p.HasExited) p.Kill(entireProcessTree: true); } catch { } }
}

public static class ProcessRunner
{
    /// Runs a tool from bin\ with no window, reading stdout/stderr line by line as UTF-8.
    public static async Task<int> RunAsync(string exe, IEnumerable<string> args,
                                           Action<string>? onOut = null, Action<string>? onErr = null,
                                           ProcessHandle? handle = null, bool lowPriority = false,
                                           CancellationToken ct = default)
    {
        var p = Start(exe, args, lowPriority);
        try { p.StandardInput.Close(); } catch { }
        return await FinishAsync(p, onOut, onErr, handle, ct).ConfigureAwait(false);
    }

    /// Starts a tool with its input open and nobody listening yet (see WarmYtDlp).
    public static Process Start(string exe, IEnumerable<string> args, bool lowPriority)
    {
        if (!File.Exists(exe)) throw new JuktoException(L("{0} is missing. Please reinstall Jukto.", Path.GetFileName(exe)));
        var psi = new ProcessStartInfo(exe)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            RedirectStandardInput = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
            WorkingDirectory = AppInfo.DataDir,
        };
        foreach (var a in args) psi.ArgumentList.Add(a);
        // deno (YouTube's JavaScript challenge) and ffmpeg are found through PATH; Python writes UTF-8.
        var path = Environment.GetEnvironmentVariable("PATH") ?? "";
        psi.Environment["PATH"] = AppInfo.BundledBin + ";" + path;
        psi.Environment["PYTHONIOENCODING"] = "utf-8";
        psi.Environment["PYTHONUTF8"] = "1";
        // yt-dlp unpacks itself into a temporary folder and can't delete it when it is stopped half way (Cancel):
        // in a folder of Jukto's own, what stays behind is cleared at the next start (YtDlp.RemoveStaleLeftovers).
        psi.Environment["TMP"] = psi.Environment["TEMP"] = AppInfo.RunDir;

        var p = new Process { StartInfo = psi, EnableRaisingEvents = true };
        p.Start();
        if (lowPriority) { try { p.PriorityClass = ProcessPriorityClass.BelowNormal; } catch { } }
        return p;
    }

    /// Reads a started tool's output until it ends; returns its exit code.
    public static async Task<int> FinishAsync(Process process, Action<string>? onOut, Action<string>? onErr,
                                              ProcessHandle? handle, CancellationToken ct)
    {
        using var p = process;
        var outDone = new TaskCompletionSource();
        var errDone = new TaskCompletionSource();
        p.OutputDataReceived += (_, e) => { if (e.Data == null) outDone.TrySetResult(); else onOut?.Invoke(e.Data); };
        p.ErrorDataReceived += (_, e) => { if (e.Data == null) errDone.TrySetResult(); else onErr?.Invoke(e.Data); };
        handle?.Attach(p);
        p.BeginOutputReadLine();
        p.BeginErrorReadLine();
        using var reg = ct.Register(() => { try { if (!p.HasExited) p.Kill(true); } catch { } });
        try
        {
            await p.WaitForExitAsync().ConfigureAwait(false);
            await Task.WhenAny(Task.WhenAll(outDone.Task, errDone.Task), Task.Delay(3000)).ConfigureAwait(false);
        }
        finally { handle?.Detach(); }
        return p.ExitCode;
    }
}

public sealed class JuktoException(string message) : Exception(message);

/// Collects output lines from another thread.
public sealed class Lines
{
    private readonly List<string> _lines = new();
    public void Add(string s) { lock (_lines) { _lines.Add(s); if (_lines.Count > 4000) _lines.RemoveRange(0, 1000); } }
    public List<string> All { get { lock (_lines) return new List<string>(_lines); } }
    public string Joined => string.Join(" ", All);

    public string? LastError
    {
        get
        {
            var all = All;
            var e = all.LastOrDefault(l => l.StartsWith("ERROR"));
            if (e != null) return e.Replace("ERROR: ", "");
            return all.LastOrDefault(l => !string.IsNullOrWhiteSpace(l));
        }
    }
}
