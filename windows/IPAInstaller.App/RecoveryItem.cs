using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Media;
using IPAInstaller.Core;

namespace IPAInstaller.App;

public sealed class RecoveryItem : INotifyPropertyChanged
{
    private static readonly SolidColorBrush OrangeFg = HexBrush("#C2410C");
    private static readonly SolidColorBrush OrangeBg = HexBrush("#FFEDD5");
    private static readonly SolidColorBrush GrayFg = HexBrush("#6B7280");
    private ImageSource? _icon;
    private bool _isSelected;
    private readonly Action<RecoveryItem, bool>? _selectionChanged;

    public RecoveryCandidate Candidate { get; }
    public OffloadedApp App => Candidate.App;

    public RecoveryItem(RecoveryCandidate candidate, Action<RecoveryItem, bool>? selectionChanged = null)
    {
        Candidate = candidate;
        _selectionChanged = selectionChanged;
    }

    public bool IsSelected
    {
        get => _isSelected;
        set
        {
            if (_isSelected == value) return;
            _isSelected = value;
            OnPropertyChanged();
            _selectionChanged?.Invoke(this, value);
        }
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    public string Name => string.IsNullOrWhiteSpace(App.Name) ? App.BundleId : App.Name;
    public string Initial => string.IsNullOrWhiteSpace(Name) ? "?" : Name.Trim()[..1].ToUpperInvariant();
    public string VersionText => string.IsNullOrWhiteSpace(App.Version) ? "версия неизвестна" : $"v{App.Version}";
    public string BundleLine => App.BundleId;
    public string StatusText => Strings.RecoveryRemovedChip;
    public Brush StatusForeground => OrangeFg;
    public Brush StatusBackground => OrangeBg;
    public string SourceText => Candidate.Source switch
    {
        RecoverySource.Library => Strings.RecoveryLibrarySource,
        RecoverySource.Purchase => Strings.RecoveryPurchaseSource,
        _ => Strings.RecoveryNoSource,
    };
    public string ActionLabel => Strings.RecoveryAction(Candidate.Source);
    public bool CanRecover => Candidate.Source != RecoverySource.None;
    public bool IsPickIpa => Candidate.Source == RecoverySource.None;
    public bool ActionEnabled => true;
    public Visibility CheckboxVisibility => CanRecover ? Visibility.Visible : Visibility.Collapsed;
    public Brush ActionForeground => Brushes.Black;

    public ImageSource? Icon
    {
        get => _icon;
        set
        {
            if (ReferenceEquals(_icon, value)) return;
            _icon = value;
            OnPropertyChanged();
        }
    }

    private static SolidColorBrush HexBrush(string hex)
    {
        var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex));
        brush.Freeze();
        return brush;
    }
}
