using System.IO;
using System.IO.Pipes;
using System.Text;

namespace Jukto.Services;

/// One Jukto at a time: a second start (a jukto:// link from Chrome, a Start-menu click) hands its arguments to the
/// running Jukto through a named pipe and quits.
public sealed class SingleInstance : IDisposable
{
    // A stable name per user. (string.GetHashCode is different in every process on .NET, which made every start —
    // every click in Chrome — think it was the first Jukto and open a new window.)
    private static readonly string Id = "Jukto-" + Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(
        Encoding.UTF8.GetBytes(Environment.UserDomainName + "\\" + Environment.UserName)))[..16];
    private readonly Mutex _mutex;
    private readonly CancellationTokenSource _cts = new();
    public bool IsFirst { get; }

    /// `waitMs`: after an update the old Jukto is still quitting; wait for it to let go.
    public SingleInstance(int waitMs = 0)
    {
        _mutex = new Mutex(false, @"Local\" + Id);
        try { IsFirst = _mutex.WaitOne(waitMs); }
        catch (AbandonedMutexException) { IsFirst = true; }
    }

    public static bool Send(string[] args)
    {
        try
        {
            using var c = new NamedPipeClientStream(".", Id, PipeDirection.Out);
            c.Connect(3000);
            var data = Encoding.UTF8.GetBytes(string.Join("\n", args.Length == 0 ? new[] { "--show" } : args));
            c.Write(data, 0, data.Length);
            return true;
        }
        catch { return false; }
    }

    public void Listen(Action<string[]> onArgs)
    {
        Task.Run(async () =>
        {
            while (!_cts.IsCancellationRequested)
            {
                try
                {
                    using var s = new NamedPipeServerStream(Id, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
                    await s.WaitForConnectionAsync(_cts.Token);
                    using var r = new StreamReader(s, Encoding.UTF8);
                    var text = await r.ReadToEndAsync();
                    onArgs(text.Split('\n', StringSplitOptions.RemoveEmptyEntries));
                }
                catch (OperationCanceledException) { break; }
                catch { await Task.Delay(200); }
            }
        });
    }

    public void Dispose()
    {
        _cts.Cancel();
        if (IsFirst) { try { _mutex.ReleaseMutex(); } catch { } }
        _mutex.Dispose();
    }
}
