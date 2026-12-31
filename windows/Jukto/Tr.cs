using System.Globalization;
using System.Windows.Data;
using Jukto.Services;

namespace Jukto;

/// A text of the interface in XAML: {local:Tr 'Paste a link to a video'}. It changes by itself with the language.
public sealed class Tr : Binding
{
    private static readonly Translate Translator = new();

    public Tr(string key) : base(nameof(Loc.Language))
    {
        Source = Loc.Shared;
        Mode = BindingMode.OneWay;
        Converter = Translator;
        ConverterParameter = key;
    }

    private sealed class Translate : IValueConverter
    {
        public object Convert(object value, Type targetType, object parameter, CultureInfo culture) => L((string)parameter);
        public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) => throw new NotSupportedException();
    }
}
