using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Jukto.Services;

namespace Jukto.Views;

/// About Jukto: version, author, GitHub, Telegram and the support QR codes (the same as on the Mac, unchanged).
public sealed class AboutWindow : Window
{
    public AboutWindow()
    {
        Ui.Setup(this, L("About Jukto"), 520);
        var stack = new StackPanel { Margin = new Thickness(24, 2, 24, 24) };

        var logo = new Image { Source = new BitmapImage(new Uri("pack://application:,,,/Assets/Logo.png")), Width = 72, Height = 72, HorizontalAlignment = HorizontalAlignment.Center };
        RenderOptions.SetBitmapScalingMode(logo, BitmapScalingMode.HighQuality);
        stack.Children.Add(logo);
        var name = Ui.Text("Jukto", 22, FontWeights.Bold); name.HorizontalAlignment = HorizontalAlignment.Center; name.Margin = new Thickness(0, 10, 0, 0);
        stack.Children.Add(name);
        var ver = Ui.Text(L("Version {0} for Windows", AppInfo.Version), 13, brush: "TextSecondary"); ver.HorizontalAlignment = HorizontalAlignment.Center;
        stack.Children.Add(ver);
        var by = Ui.Text(L("Made by {0}", AppInfo.Author), 13, brush: "TextSecondary"); by.HorizontalAlignment = HorizontalAlignment.Center; by.Margin = new Thickness(0, 2, 0, 16);
        stack.Children.Add(by);

        var links = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 18) };
        links.Children.Add(Ui.Button("GitHub", (_, _) => Ui.OpenUrl(AppInfo.GitHubUrl)));
        links.Children.Add(Ui.Button("Telegram", (_, _) => Ui.OpenUrl(AppInfo.TelegramUrl)));
        stack.Children.Add(links);

        var support = Ui.Text(L("If you'd like to say thank you :)"), 14, FontWeights.SemiBold); support.HorizontalAlignment = HorizontalAlignment.Center; support.Margin = new Thickness(0, 0, 0, 10);
        stack.Children.Add(support);
        var qrs = new UniformGrid();
        qrs.Children.Add(Qr("Mbank.jpg", "MBank\n" + AppInfo.MBankLabel, null));
        qrs.Children.Add(Qr("USDT.jpg", "USDT (TRC20/ERC20)", AppInfo.UsdtAddress));
        stack.Children.Add(qrs);

        var close = Ui.Button(L("Close"), (_, _) => Close(), accent: true);
        close.HorizontalAlignment = HorizontalAlignment.Right; close.Margin = new Thickness(0, 18, 0, 0); close.IsDefault = true; close.IsCancel = true;
        stack.Children.Add(close);
        Content = stack;
    }

    private static UIElement Qr(string file, string label, string? copy)
    {
        var p = new StackPanel { Margin = new Thickness(8, 0, 8, 0) };
        var img = new Image { Source = new BitmapImage(new Uri("pack://application:,,,/Assets/" + file)), Width = 170, Height = 170 };
        RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.HighQuality);
        p.Children.Add(new SmoothBorder { CornerRadius = 12, Background = Brushes.White, Padding = new Thickness(6), Child = img, HorizontalAlignment = HorizontalAlignment.Center });
        var t = Ui.Text(label, 12, brush: "TextSecondary"); t.TextAlignment = TextAlignment.Center; t.HorizontalAlignment = HorizontalAlignment.Center; t.Margin = new Thickness(0, 6, 0, 0);
        p.Children.Add(t);
        if (copy != null)
        {
            var b = new Button { Style = Ui.Res<Style>("LinkButton"), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 4, 0, 0),
                                 Content = new TextBlock { Text = L("Copy address"), FontSize = 12 }, ToolTip = copy };
            b.Click += (_, _) => { try { Clipboard.SetText(copy); ((TextBlock)b.Content).Text = L("Copied"); } catch { } };
            p.Children.Add(b);
        }
        return p;
    }
}
