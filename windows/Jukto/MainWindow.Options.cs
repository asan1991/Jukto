using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Jukto.Services;
using Jukto.Views;

namespace Jukto;

/// Under the picture: what to save, how good, which part, and Download (OptionsBar.swift in the Mac app).
public partial class MainWindow
{
    private SaveKind _kind = SaveKind.Video;
    private OutputFormat _container = OutputFormat.Mp4;
    /// Audio: the sound track exactly as the site has it, instead of an MP3.
    private bool _original;
    /// The size asked for last: the best there is (null), or at most this. Kept from video to video, also when one
    /// of them is smaller.
    private int? _wish;
    private SubtitleMode _subs = SubtitleMode.Off;
    private SubtitleTrack? _track;
    private CoverMode _cover = CoverMode.Off;
    private string? _audioTrack;
    private int? _limit;
    /// The subtitle and cover choices to come back to from Extras.
    private (SubtitleMode subs, SubtitleTrack? track, CoverMode cover)? _beforeExtras;

    private bool _trimming;
    private double _clipStart, _clipEnd;

    private MediaOffer Offer => _metadata?.Offer ?? new MediaOffer();
    private QualityChoice? Choice => Offer.Choice(_wish);
    private double Length => _metadata?.Duration ?? 0;
    private bool ExtrasOnly => _kind == SaveKind.Extras || (_kind == SaveKind.Audio && _original);
    private bool CanTrim => Length > 1 && !ExtrasOnly;
    private bool Trimming => _trimming && CanTrim;
    private bool HasClip => Trimming && (_clipStart > 0.05 || _clipEnd < Length - 0.05);
    private double Share => HasClip ? Math.Clamp((_clipEnd - _clipStart) / Length, 0, 1) : 1;

    private void LoadOptions()
    {
        var s = Settings.Current;
        _container = s.Format switch { "webm" => OutputFormat.Webm, _ => OutputFormat.Mp4 };
        if (s.Format == "mp3") _kind = SaveKind.Audio;
        _wish = int.TryParse(s.Resolution, out var h) ? h : null;
    }

    private void SaveOptions()
    {
        var s = Settings.Current;
        if (_kind != SaveKind.Extras) s.Format = _kind == SaveKind.Audio ? "mp3" : _container.ToString().ToLowerInvariant();
        s.Resolution = _wish?.ToString(CultureInfo.InvariantCulture) ?? "best";
        s.Save();
    }

    /// A new video: untrimmed, with nothing chosen that only the last one had.
    private void ResetOptions()
    {
        _trimming = false; _clipStart = 0; _clipEnd = Length;
        if (_kind == SaveKind.Extras) SetKind(SaveKind.Video);
        _audioTrack = null;
        _subs = SubtitleMode.Off;
        _track = _metadata?.PreferredSubtitles;
        if (_metadata != null) Strip.Show(_metadata, null);
        RefreshOptions();
        RefreshClip();
    }

    private void StartExtras()
    {
        _cover = CoverMode.File;
        if (_metadata?.SubtitleTracks.Count > 0) { if (_subs != SubtitleMode.Vtt) _subs = SubtitleMode.Srt; }
        else _subs = SubtitleMode.Off;
    }

    private void SetKind(SaveKind kind)
    {
        if (kind == _kind) return;
        if (_beforeExtras is { } b) { (_subs, _track, _cover) = b; _beforeExtras = null; }
        _kind = kind;
        if (kind == SaveKind.Extras) { _beforeExtras = (_subs, _track, _cover); StartExtras(); }
        SaveOptions();
        RefreshOptions();
        RefreshClip();
    }

    private void Kind_Click(object sender, RoutedEventArgs e) =>
        SetKind(sender == KindAudio ? SaveKind.Audio : sender == KindExtras ? SaveKind.Extras : SaveKind.Video);

    // MARK: the line itself
    private void RefreshOptions()
    {
        KindVideo.IsChecked = _kind == SaveKind.Video;
        KindAudio.IsChecked = _kind == SaveKind.Audio;
        KindExtras.IsChecked = _kind == SaveKind.Extras;

        (QualityName.Text, QualityNote.Text) = _kind switch
        {
            SaveKind.Video => (Choice?.Label ?? (_wish is { } w ? Format.HeightName(w) : "Best quality"), _container.ToString().ToUpperInvariant()),
            SaveKind.Audio => _original ? ("Original", "sound track") : ("MP3", ""),
            _ => (string.Join(" + ", new[] { _subs != SubtitleMode.Off ? "Subtitles" : null, _cover != CoverMode.Off ? "Cover" : null }.Where(x => x != null)) is { Length: > 0 } t ? t : "Nothing chosen", ""),
        };

        TrimButton.Visibility = CanTrim ? Visibility.Visible : Visibility.Collapsed;
        TrimButton.Tag = Trimming ? "on" : null;
        TrimButton.ToolTip = Trimming ? "Save the whole video" : "Save only a part of the video";
        TrimText.Text = Trimming ? Format.Timecode(_clipEnd - _clipStart) : "Trim";
        TrimText.FontFamily = (FontFamily)FindResource(Trimming ? "MonoFont" : "UiFont");

        MoreButton.Visibility = _kind == SaveKind.Extras ? Visibility.Collapsed : Visibility.Visible;
        // something in there differs from the usual
        MoreDot.Visibility = _cover != CoverMode.Off || _audioTrack != null || (_limit != null && !ExtrasOnly)
            || (_kind == SaveKind.Video && (_subs != SubtitleMode.Off || _container != OutputFormat.Mp4)) ? Visibility.Visible : Visibility.Collapsed;

        DownloadSize.Text = DownloadSizeText() ?? "";
        DownloadButton.IsEnabled = _metadata != null && !(_kind == SaveKind.Extras && _subs == SubtitleMode.Off && _cover == CoverMode.Off);
        DownloadButton.ToolTip = "Save to " + FolderText.Text;
        FitBar();
        if (QualityPopup.IsOpen) BuildQuality();
        if (MorePopup.IsOpen) BuildMore();
    }

    /// One line when there is room for it, then without words where a symbol says it, then two lines.
    private void FitBar()
    {
        var room = Frame.ActualWidth - Work.Margin.Left - Work.Margin.Right;
        if (room <= 0) return;
        for (var mode = 0; mode < 3; mode++)
        {
            var small = mode == 2;
            QualityNote.Visibility = mode == 0 && QualityNote.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            TrimText.Visibility = mode == 0 ? Visibility.Visible : Visibility.Collapsed;
            TrimButton.Padding = new Thickness(mode == 0 ? 18 : 0, 0, mode == 0 ? 18 : 0, 0);
            DownloadSize.Visibility = mode != 1 && !_justAdded && DownloadSize.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            var h = small ? 44.0 : 52.0;
            foreach (var c in new FrameworkElement[] { KindBox, QualityButton, TrimButton, MoreButton, DownloadButton })
            {
                c.Height = h;
                Grid.SetRow(c, 0);
            }
            TrimButton.MinWidth = MoreButton.Width = MoreButton.MinWidth = h;
            MoreGrid.Width = MoreGrid.Height = h - 4;
            KindBox.CornerRadius = small ? 13 : 16;
            Grid.SetColumnSpan(KindBox, small ? 3 : 1);
            KindBox.HorizontalAlignment = small ? HorizontalAlignment.Left : HorizontalAlignment.Stretch;
            Grid.SetColumn(QualityButton, small ? 0 : 1);
            Grid.SetColumn(TrimButton, small ? 4 : 2);
            TrimButton.HorizontalAlignment = small ? HorizontalAlignment.Right : HorizontalAlignment.Stretch;
            Grid.SetColumn(MoreButton, small ? 5 : 3);
            MoreButton.Margin = small ? new Thickness(0) : new Thickness(0, 0, 10, 0);
            Grid.SetColumn(DownloadButton, small ? 1 : 5);
            Grid.SetColumnSpan(DownloadButton, small ? 5 : 1);
            if (small) { Grid.SetRow(QualityButton, 1); Grid.SetRow(DownloadButton, 1); }
            QualityButton.VerticalAlignment = DownloadButton.VerticalAlignment = VerticalAlignment.Bottom;
            Bar.RowDefinitions[1].Height = small ? new GridLength(52) : GridLength.Auto;
            if (small) return;
            double needed = 0;
            foreach (UIElement c in Bar.Children) { c.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity)); needed += c.DesiredSize.Width; }
            Bar.InvalidateMeasure();
            if (needed <= room) return;
        }
    }

    // MARK: how large it will be
    private string? SizeText(double? bytes, bool exact) => bytes is { } b ? (exact ? "" : "~") + Format.Size(b) : null;
    private string? VideoSize(QualityChoice c) => Offer.Estimate(c, _container) is { } e ? SizeText(e.Bytes * Share, e.Exact && !HasClip) : null;
    private string? SoundSize(bool original)
    {
        if (original) return SizeText(Offer.SoundBytes(), true);
        if (Length <= 0 || (Offer.Sounds.Count == 0 && Offer.Choices.Count == 0)) return null;
        return SizeText(245 * 125 * Length * Share, false);           // MP3 at its best variable quality
    }
    /// The figure on the Download button.
    private string? DownloadSizeText()
    {
        if (_limit is { } mb && !ExtrasOnly) return mb + " MB";
        return _kind switch
        {
            SaveKind.Video => Choice is { } c ? VideoSize(c) : null,
            SaveKind.Audio => SoundSize(_original),
            _ => null,
        };
    }

    // MARK: the two panels that open from the line
    private DateTime _popupClosed;
    private object? _popupWas;
    /// A click on the button closes an open panel first (StaysOpen=False), then arrives here: it must stay closed.
    private bool JustClosed(Popup p) => ReferenceEquals(_popupWas, p) && (DateTime.UtcNow - _popupClosed).TotalMilliseconds < 250;
    private void Popup_Closed(object? sender, EventArgs e) { _popupClosed = DateTime.UtcNow; _popupWas = sender; }

    private void Quality_Click(object sender, RoutedEventArgs e) { if (!JustClosed(QualityPopup)) OpenPanel(QualityPopup, BuildQuality); }
    private void More_Click(object sender, RoutedEventArgs e) { if (!JustClosed(MorePopup)) OpenPanel(MorePopup, BuildMore); }

    private void OpenPanel(Popup p, Action build)
    {
        build();
        p.Child.KeyDown -= Panel_KeyDown;
        p.Child.KeyDown += Panel_KeyDown;
        // over the middle of its button, but inside the window
        var card = (FrameworkElement)p.Child;
        card.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        var button = (FrameworkElement)p.PlacementTarget;
        var x = button.TranslatePoint(new Point(0, 0), Frame).X;
        p.HorizontalOffset = Math.Max(16 - x, Math.Min((button.ActualWidth - card.DesiredSize.Width) / 2, Frame.ActualWidth - 16 - x - card.DesiredSize.Width));
        p.IsOpen = true;
        if (_preview) return;
        // the chosen line takes the keyboard, so the arrows work at once
        Dispatcher.BeginInvoke(() =>
        {
            var chosen = Descendants(p.Child).OfType<RadioButton>().FirstOrDefault(r => r.IsChecked == true);
            if (chosen != null && InputManager.Current.MostRecentInputDevice is KeyboardDevice) chosen.Focus();
        }, DispatcherPriority.Input);
    }

    private void Panel_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Escape) return;
        var wasQuality = QualityPopup.IsOpen;
        QualityPopup.IsOpen = MorePopup.IsOpen = false;
        (wasQuality ? QualityButton : MoreButton).Focus();
        e.Handled = true;
    }

    private static IEnumerable<DependencyObject> Descendants(DependencyObject o)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(o); i++)
        {
            var c = VisualTreeHelper.GetChild(o, i);
            yield return c;
            foreach (var d in Descendants(c)) yield return d;
        }
    }

    /// The sizes the video really comes in, with what each one weighs.
    private void BuildQuality()
    {
        QualityPanel.Children.Clear();
        if (_kind == SaveKind.Extras)
        {
            QualityPanel.Margin = new Thickness(18, 18, 18, 6);
            QualityPanel.Width = double.NaN;
            AddRows(QualityPanel, "subtitles", "cover");
            return;
        }
        QualityPanel.Margin = new Thickness(8);
        QualityPanel.Width = 340;
        if (_kind == SaveKind.Audio)
        {
            QualityRow("MP3", "plays anywhere", SoundSize(false), !_original, () => _original = false);
            QualityRow("Original", "as the site has it", SoundSize(true), _original, () => _original = true);
        }
        else if (Offer.Choices.Count == 0)
        {
            // The page doesn't say which sizes it has.
            var max = _metadata?.MaxHeight ?? 1080;
            QualityRow("Best", "the largest there is", null, _wish == null, () => _wish = null);
            foreach (var h in new[] { 4320, 2160, 1440, 1080, 720, 480, 360 }.Where(h => h <= max))
                QualityRow(Format.HeightName(h), "at most", null, _wish == h, () => _wish = h);
        }
        else
        {
            foreach (var c in Offer.Choices)
            {
                var e = Offer.Estimate(c, _container);
                var note = e == null || e.Codec == Codec.Other ? _container.ToString().ToUpperInvariant() : MediaStream.Name(e.Codec);
                if (e?.Fps > 30) note += $", {e.Fps} fps";
                QualityRow(c.Label, note, VideoSize(c), c == Choice, () => _wish = c == Offer.Choices[0] ? null : c.Size);
            }
        }
    }

    private void QualityRow(string title, string note, string? size, bool on, Action pick)
    {
        var g = new Grid();
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(72) });
        g.ColumnDefinitions.Add(new ColumnDefinition());
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var n = new TextBlock { Text = note, FontSize = 13, FontWeight = FontWeights.Medium, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        if (on) n.Opacity = 0.92; else n.SetResourceReference(TextBlock.ForegroundProperty, "TextSecondary");
        Grid.SetColumn(n, 1);
        g.Children.Add(new TextBlock { Text = title, FontSize = 14, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center });
        g.Children.Add(n);
        if (size != null)
        {
            var s = new TextBlock { Text = size, FontSize = 13, FontFamily = (FontFamily)FindResource("MonoFont"), VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(s, 2);
            g.Children.Add(s);
        }
        var row = new RadioButton { Style = (Style)FindResource("QualityRow"), GroupName = "quality", Content = g, IsChecked = on, Margin = new Thickness(0, 1, 0, 1) };
        System.Windows.Automation.AutomationProperties.SetName(row, string.Join(", ", new[] { title, note, size }.Where(x => x != null)));
        void Pick() { pick(); QualityPopup.IsOpen = false; SaveOptions(); RefreshOptions(); RefreshClip(); }
        row.Click += (_, _) => Pick();                // also the line that is chosen already
        row.PreviewKeyDown += (_, e) => { if (e.Key == Key.Enter) { e.Handled = true; Pick(); } };
        QualityPanel.Children.Add(row);
    }

    /// What opens from the "…" button.
    private void BuildMore()
    {
        MorePanel.Children.Clear();
        if (_kind == SaveKind.Audio)
        {
            if (_original) AddRows(MorePanel, "language", "cover"); else AddRows(MorePanel, "language", "cover", "limit");
        }
        else AddRows(MorePanel, "container", "subtitles", "language", "cover", "limit");
    }

    /// The options as labelled rows of small buttons. Rows that make no sense for the video (one language, no
    /// subtitles) are left out.
    private void AddRows(Panel panel, params string[] parts)
    {
        // Every choice shows the panel anew; the keyboard stays where it was.
        void Set(Action change, string id)
        {
            change();
            RefreshOptions(); RefreshClip(); SaveOptions();
            Dispatcher.BeginInvoke(() => Descendants(panel).OfType<FrameworkElement>().FirstOrDefault(e => Equals(e.Tag, id))?.Focus(), DispatcherPriority.Input);
        }
        WrapPanel Row(string title)
        {
            var label = Ui.Text(title, 13, FontWeights.Medium, "TextSecondary", wrap: false);
            label.Width = 92; label.VerticalAlignment = VerticalAlignment.Top; label.Margin = new Thickness(0, 7, 0, 0);
            var items = new WrapPanel { MaxWidth = 430 };
            panel.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 6), Children = { label, items } });
            return items;
        }
        void Pill(WrapPanel line, string group, string label, bool on, Action change)
        {
            var id = group + " " + label;
            var b = new RadioButton { Style = (Style)FindResource("Pill"), GroupName = group, Content = label, IsChecked = on, Tag = id };
            b.Click += (_, _) => Set(change, id);
            line.Children.Add(b);
        }

        var tracks = _metadata?.SubtitleTracks ?? new List<SubtitleTrack>();
        foreach (var part in parts)
        {
            switch (part)
            {
                case "container":
                    var f = Row("Format");
                    foreach (var c in new[] { OutputFormat.Mp4, OutputFormat.Webm })
                        Pill(f, "container", c.ToString().ToUpperInvariant(), _container == c, () =>
                        {
                            _container = c;
                            if (c == OutputFormat.Webm && _cover == CoverMode.Embed) _cover = CoverMode.File;       // .webm can't hold a cover
                        });
                    break;
                case "subtitles":
                    if (tracks.Count == 0)
                    {
                        if (_kind != SaveKind.Extras) break;
                        var none = Ui.Text("This video has none", 13, FontWeights.Medium, "TextSecondary");
                        none.Margin = new Thickness(0, 7, 0, 8);
                        Row("Subtitles").Children.Add(none);
                        break;
                    }
                    var s = Row("Subtitles");
                    Pill(s, "subs", "Off", _subs == SubtitleMode.Off, () => _subs = SubtitleMode.Off);
                    if (_kind != SaveKind.Extras) Pill(s, "subs", "Inside the video", _subs == SubtitleMode.Embed, () => _subs = SubtitleMode.Embed);
                    Pill(s, "subs", "SRT file", _subs == SubtitleMode.Srt, () => _subs = SubtitleMode.Srt);
                    Pill(s, "subs", "VTT file", _subs == SubtitleMode.Vtt, () => _subs = SubtitleMode.Vtt);
                    if (_subs != SubtitleMode.Off)
                        Row("").Children.Add(Menu("Subtitle language", tracks.Select(t => ((object)t, t.ToString() ?? t.Code)), _track, v => Set(() => _track = (SubtitleTrack)v, "Subtitle language")));
                    break;
                case "language":
                    var languages = _metadata?.AudioLanguages ?? new List<string>();
                    if (languages.Count < 2) break;
                    var l = Row("Language");
                    Pill(l, "sound", "Default", _audioTrack == null, () => _audioTrack = null);
                    if (_kind == SaveKind.Video) Pill(l, "sound", "All of them", _audioTrack == "*", () => _audioTrack = "*");
                    l.Children.Add(Menu("Sound language", languages.Select(c => ((object)c, LanguageName(c))), _audioTrack is null or "*" ? null : _audioTrack, v => Set(() => _audioTrack = (string)v, "Sound language")));
                    break;
                case "cover":
                    var a = Row("Cover");
                    Pill(a, "cover", "Off", _cover == CoverMode.Off, () => _cover = CoverMode.Off);
                    Pill(a, "cover", "JPG file", _cover == CoverMode.File || (_cover == CoverMode.Embed && ExtrasOnly), () => _cover = CoverMode.File);
                    if (!ExtrasOnly && !(_kind == SaveKind.Video && _container == OutputFormat.Webm))
                        Pill(a, "cover", "Inside the file", _cover == CoverMode.Embed, () => _cover = CoverMode.Embed);
                    break;
                case "limit":
                    var m = Row("Size limit");
                    Pill(m, "limit", "None", _limit == null, () => _limit = null);
                    Pill(m, "limit", "Fit into…", _limit != null, () => _limit ??= 25);
                    if (_limit is { } mb)
                    {
                        var box = new TextBox { Style = (Style)FindResource("Field"), Text = mb.ToString(CultureInfo.InvariantCulture), Width = 66, Height = 34, Padding = new Thickness(8, 4, 8, 4), FontSize = 13,
                                                TextAlignment = TextAlignment.Right, MaxLength = 5, FontFamily = (FontFamily)FindResource("MonoFont"), Tag = "limit box", Margin = new Thickness(0, 0, 6, 6) };
                        System.Windows.Automation.AutomationProperties.SetName(box, "Megabytes at most");
                        // applied as it is typed; the line below the picture follows, this panel stays as it is
                        box.TextChanged += (_, _) => { if (int.TryParse(box.Text, out var v) && v > 0) { _limit = v; DownloadSize.Text = DownloadSizeText() ?? ""; FitBar(); } };
                        m.Children.Add(box);
                        var unit = Ui.Text("MB", 13, brush: "TextSecondary"); unit.Margin = new Thickness(0, 7, 0, 0);
                        m.Children.Add(unit);
                    }
                    break;
            }
        }
    }

    private sealed record Line(object Value, string Label) { public override string ToString() => Label; }

    private ComboBox Menu(string name, IEnumerable<(object value, string label)> items, object? chosen, Action<object> pick)
    {
        var lines = items.Select(i => new Line(i.value, i.label)).ToList();
        var c = new ComboBox { Style = (Style)FindResource("Drop"), MinWidth = 190, Margin = new Thickness(0, 0, 6, 6), Tag = name, ItemsSource = lines };
        System.Windows.Automation.AutomationProperties.SetName(c, name);
        c.SelectedItem = lines.FirstOrDefault(l => Equals(l.Value, chosen));
        c.SelectionChanged += (_, _) => { if (c.SelectedItem is Line l) pick(l.Value); };
        return c;
    }

    private static string LanguageName(string code)
    {
        try { return CultureInfo.GetCultureInfo(code).EnglishName is { Length: > 0 } n && !n.StartsWith("Unknown") ? n : code; }
        catch { return code; }
    }

    // MARK: which part
    private void Trim_Click(object sender, RoutedEventArgs e)
    {
        _trimming = !Trimming;
        if (_trimming && _clipEnd <= _clipStart) { _clipStart = 0; _clipEnd = Length; }
        RefreshClip();
        RefreshOptions();
    }

    private void RefreshClip()
    {
        TrimRow.Visibility = Trimming ? Visibility.Visible : Visibility.Collapsed;
        if (!Trimming) return;
        ClipStartBox.Width = ClipEndBox.Width = Length >= 3600 ? 84 : 62;
        Strip.SetRange(_clipStart, _clipEnd);
        if (!ClipStartBox.IsKeyboardFocused) ClipStartBox.Text = Format.PreciseTimecode(_clipStart);
        if (!ClipEndBox.IsKeyboardFocused) ClipEndBox.Text = Format.PreciseTimecode(_clipEnd);
    }

    private void Strip_Changed()
    {
        (_clipStart, _clipEnd) = (Strip.Start, Strip.End);
        RefreshClip();
        TrimText.Text = Format.Timecode(_clipEnd - _clipStart);
        DownloadSize.Text = DownloadSizeText() ?? "";
    }

    private void ClipBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.Enter) return;
        CommitClipBox((TextBox)sender);
        ((TextBox)sender).SelectAll();
        e.Handled = true;
    }
    private void ClipBox_Commit(object sender, KeyboardFocusChangedEventArgs e) => CommitClipBox((TextBox)sender);

    /// A typed time ("1:23", "0:01:23", "83.5"): kept inside the video and at least a second away from the other end.
    private void CommitClipBox(TextBox box)
    {
        if (!Trimming) return;
        var start = box == ClipStartBox;
        if (Format.ParseTime(box.Text) is { } t) { if (start) Strip.MoveStart(t); else Strip.MoveEnd(t); }
        Strip_Changed();
        box.Text = Format.PreciseTimecode(start ? _clipStart : _clipEnd);
    }

    // MARK: download
    private DownloadOptions CurrentOptions()
    {
        var best = Offer.Choices.Count > 0 && Choice == Offer.Choices[0];
        var o = new DownloadOptions
        {
            Kind = _kind,
            Original = _kind == SaveKind.Audio && _original,
            Format = _kind == SaveKind.Audio ? OutputFormat.Mp3 : _container,
            Height = _kind != SaveKind.Video || best ? null : Choice?.Short ?? _wish,
            Subtitles = _kind == SaveKind.Audio ? SubtitleMode.Off : _subs,
            SubtitleTrack = _track,
            Cover = _cover == CoverMode.Embed && (ExtrasOnly || (_kind == SaveKind.Video && _container == OutputFormat.Webm)) ? CoverMode.File : _cover,
            AudioTrack = _kind == SaveKind.Extras || (_kind == SaveKind.Audio && _audioTrack == "*") ? null : _audioTrack,
            TargetSizeMb = ExtrasOnly ? null : _limit,
        };
        if (HasClip)
        {
            o.ClipStart = _clipStart;
            o.ClipEnd = _clipEnd >= Length - 0.05 ? null : _clipEnd;   // to the end: no end time
        }
        return o;
    }

    private bool _justAdded;

    /// Hands the video to the downloads list. It stays on the stage, so another size or another part can follow.
    private async void Download_Click(object sender, RoutedEventArgs e)
    {
        if (_metadata == null || _justAdded) return;
        if (ClipStartBox.IsKeyboardFocused) CommitClipBox(ClipStartBox);
        if (ClipEndBox.IsKeyboardFocused) CommitClipBox(ClipEndBox);
        var dir = Settings.Current.SaveDirectory;
        try { System.IO.Directory.CreateDirectory(dir); }
        catch { Say("The save folder can't be used. Choose another one below."); return; }
        DownloadManager.Shared.Enqueue(_metadata, CurrentOptions(), dir);
        _justAdded = true;
        (DownloadIcon.Text, DownloadText.Text) = ("\uE73E", "Added");
        FitBar();
        await Task.Delay(1400);
        _justAdded = false;
        (DownloadIcon.Text, DownloadText.Text) = ("\uE896", "Download");
        FitBar();
    }
}
