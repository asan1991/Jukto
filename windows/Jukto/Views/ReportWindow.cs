using System.Windows;
using System.Windows.Controls;
using Jukto.Services;

namespace Jukto.Views;

/// Report a Problem: shows exactly what will be sent; nothing leaves the computer until Send is pressed.
public sealed class ReportWindow : Window
{
    private readonly ProblemReport _report = new();
    private readonly TextBox _comment;
    private readonly TextBox _contact;
    private readonly CheckBox _events;
    private readonly TextBlock _status;

    public ReportWindow((string name, string summary, string log)? crash)
    {
        Ui.Setup(this, L("Report a Problem"), 560);
        if (crash is { } c) { _report.crashName = c.name; _report.crashSummary = c.summary; _report.crashLog = c.log; }

        var stack = new StackPanel { Margin = new Thickness(22, 2, 22, 22) };
        stack.Children.Add(Ui.Text(crash != null ? L("Jukto quit unexpectedly") : L("Report a problem"), 17, FontWeights.Bold));
        var intro = Ui.Text(L("Tell what happened. The report holds your Windows version, Jukto's version and (if you like) Jukto's recent events — no links, no file names."),
                            12.5, brush: "TextSecondary");
        intro.Margin = new Thickness(0, 6, 0, 14);
        stack.Children.Add(intro);

        stack.Children.Add(Ui.Text(L("What happened?"), 12.5, FontWeights.SemiBold));
        _comment = new TextBox { Style = Ui.Res<Style>("Field"), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 110,
                                 VerticalContentAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 6, 0, 12), Tag = L("e.g. Instagram reels don't download, the error says…") };
        stack.Children.Add(_comment);
        stack.Children.Add(Ui.Text(L("Contact (optional: Telegram or e-mail, for an answer)"), 12.5, FontWeights.SemiBold));
        _contact = new TextBox { Style = Ui.Res<Style>("Field"), Margin = new Thickness(0, 6, 0, 8) };
        stack.Children.Add(_contact);
        _events = new CheckBox { Content = L("Include Jukto's recent events"), IsChecked = true, Style = Ui.Res<Style>("Toggle"), Margin = new Thickness(0, 6, 0, 14) };
        stack.Children.Add(_events);

        _status = Ui.Text("", 12.5, brush: "TextSecondary");
        _status.Margin = new Thickness(0, 0, 0, 10);
        stack.Children.Add(_status);

        var buttons = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        buttons.Children.Add(Ui.Button(L("Save to File"), (_, _) => SaveFile()));
        buttons.Children.Add(Ui.Button(L("Open on GitHub"), (_, _) => { Ui.OpenUrl(Reporter.GitHubIssueUrl(Fill())); Close(); }));
        buttons.Children.Add(Ui.Button(L("Cancel|dialog"), (_, _) => Close()));
        buttons.Children.Add(Ui.Button(L("Send Report"), async (b, _) => await Send((Button)b!), accent: true));
        stack.Children.Add(buttons);
        Content = stack;
        Loaded += (_, _) => _comment.Focus();
    }

    private ProblemReport Fill()
    {
        _report.comment = _comment.Text.Trim();
        _report.contact = _contact.Text.Trim();
        _report.events = _events.IsChecked == true ? Log.Recent() : "";
        _report.components = System.IO.Path.GetFileName(AppInfo.YtDlp);
        return _report;
    }

    private async Task Send(Button b)
    {
        b.IsEnabled = false;
        _status.Text = L("Sending…");
        try
        {
            var v = await YtDlp.VersionAsync();
            Fill().components = "yt-dlp " + (v ?? "?");
            await Reporter.SendAsync(_report);
            Dialog.Info(this, L("Thank you!"), L("The report was sent."));
            Close();
        }
        catch (Exception e) { _status.Text = e.Message; b.IsEnabled = true; }
    }

    private void SaveFile()
    {
        try
        {
            var path = Reporter.SaveToFile(Fill());
            DownloadManager.ShowInExplorer(path);
            _status.Text = L("Saved on the Desktop: {0}", System.IO.Path.GetFileName(path));
        }
        catch (Exception e) { _status.Text = e.Message; }
    }
}
