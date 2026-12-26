using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Threading;
using Jukto.Services;

namespace Jukto;

public partial class App : Application
{
    private SingleInstance? _single;
    public static string[] StartArgs { get; private set; } = Array.Empty<string>();
    /// Started by CI for a photograph: nothing is saved.
    public static bool IsPreview => Array.IndexOf(StartArgs, "--design-preview") >= 0;

    protected override void OnStartup(StartupEventArgs e)
    {
        StartArgs = e.Args;
        DispatcherUnhandledException += OnUiCrash;
        AppDomain.CurrentDomain.UnhandledException += (_, ev) => { if (ev.ExceptionObject is Exception ex) Reporter.RecordCrash(ex); };
        TaskScheduler.UnobservedTaskException += (_, ev) => { Log.Record("task", ev.Exception.GetBaseException().Message); ev.SetObserved(); };

        if (e.Args.Length == 2 && e.Args[0] == "--test-update")
        {
            var code = Task.Run(() => Updater.TestUpdateAsync(e.Args[1])).GetAwaiter().GetResult();
            Shutdown(code);
            return;
        }
        if (e.Args.Length >= 5 && e.Args[0] == "--test-download")
        {
            var code = Task.Run(() => SelfTest.DownloadAsync(e.Args)).GetAwaiter().GetResult();
            Shutdown(code);
            return;
        }
        if (e.Args.Length >= 3 && e.Args[0] == "--test-options")
        {
            var code = Task.Run(() => SelfTest.OptionsAsync(e.Args)).GetAwaiter().GetResult();
            Shutdown(code);
            return;
        }
        var preview = Array.IndexOf(e.Args, "--design-preview") >= 0;
        // After a patch the old Jukto is still quitting: wait for it, then take over.
        var wait = 0;
        var i = Array.IndexOf(e.Args, "--after-update");
        if (i >= 0 && i + 1 < e.Args.Length && int.TryParse(e.Args[i + 1], out var pid))
        {
            try { Process.GetProcessById(pid).WaitForExit(20000); } catch { }
            wait = 5000;
        }
        if (!preview)
        {
            _single = new SingleInstance(wait);
            if (!_single.IsFirst)
            {
                SingleInstance.Send(e.Args);
                Shutdown();
                return;
            }
        }

        if (preview) Settings.Current.Appearance = Array.IndexOf(e.Args, "--light") >= 0 ? "light" : "dark";   // not saved
        ApplyTheme(Settings.Current.Appearance);
        base.OnStartup(e);
        if (!preview)
        {
            Updater.CleanupOldFiles();
            YtDlp.ClearTemp();
            if (Settings.Current.LastVersion != AppInfo.Version)
            {
                try { File.Delete(Path.Combine(AppInfo.UpdatedBin, "yt-dlp.exe")); } catch { }
                Settings.Current.LastVersion = AppInfo.Version; Settings.Current.Save();
            }
            WarmYtDlp.Open();
            WarmYtDlp.Prepare(WarmYtDlp.Role.Analyze);      // the first link won't wait for yt-dlp to start
            Activated += (_, _) => WarmYtDlp.AppActivated();
            Deactivated += (_, _) => WarmYtDlp.AppDeactivated();
            BrowserLink.Register();
            ChromeExtension.RefreshIfInstalled();
        }
        var w = new MainWindow(preview);
        MainWindow = w;
        // Started by a download click in the browser: Jukto opens minimized (progress shows on its taskbar button)
        // instead of jumping in front of the page.
        if (!preview && e.Args.Any(a => BrowserLink.Parse(a)?.Mode is "best" or "mp3"))
        {
            w.ShowActivated = false;
            w.WindowState = WindowState.Minimized;
        }
        w.Show();
        _single?.Listen(args => Dispatcher.BeginInvoke(() => w.HandleArgs(args)));
        if (!preview)
        {
            Bridge.OnRequest = w.HandleBrowser;    // clicks in the browser reach Jukto directly (127.0.0.1)
            Bridge.Start();
        }
        w.HandleArgs(e.Args);
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _single?.Dispose();
        Bridge.Stop();
        WarmYtDlp.Close();
        base.OnExit(e);
    }

    private void OnUiCrash(object sender, DispatcherUnhandledExceptionEventArgs e)
    {
        Reporter.RecordCrash(e.Exception);
        // Keep running when it is safe to: show the error instead of disappearing.
        e.Handled = true;
        if (StartArgs.Contains("--design-preview"))   // CI: no one to press OK; fail with the error recorded
        {
            Shutdown(3);
            return;
        }
        MessageBox.Show("Something went wrong: " + e.Exception.Message + "\n\nYou can send a report from Settings.",
                        "Jukto", MessageBoxButton.OK, MessageBoxImage.Warning);
    }

    public static void ApplyTheme(string appearance)
    {
        var dicts = Current.Resources.MergedDictionaries;
        var colors = new ResourceDictionary { Source = new Uri(appearance == "light" ? "Themes/Light.xaml" : "Themes/Dark.xaml", UriKind.Relative) };
        dicts[0] = colors;
        foreach (Window w in Current.Windows) Native.StyleWindow(w);
    }

    public static bool IsDark => Settings.Current.Appearance != "light";
}
