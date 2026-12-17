using System.Diagnostics;
using System.Windows;
using System.Windows.Threading;
using Jukto.Services;

namespace Jukto;

public partial class App : Application
{
    private SingleInstance? _single;
    public static string[] StartArgs { get; private set; } = Array.Empty<string>();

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
            BrowserLink.Register();
            ChromeExtension.RefreshIfInstalled();
        }
        var w = new MainWindow(preview);
        MainWindow = w;
        w.Show();
        _single?.Listen(args => Dispatcher.BeginInvoke(() => w.HandleArgs(args)));
        w.HandleArgs(e.Args);
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _single?.Dispose();
        base.OnExit(e);
    }

    private void OnUiCrash(object sender, DispatcherUnhandledExceptionEventArgs e)
    {
        Reporter.RecordCrash(e.Exception);
        // Keep running when it is safe to: show the error instead of disappearing.
        e.Handled = true;
        MessageBox.Show("Something went wrong: " + e.Exception.Message + "\n\nYou can send a report from the ⚑ button.",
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
