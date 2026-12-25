using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Media;
using IPAInstaller.Core;

namespace IPAInstaller.App;

public sealed class AppRowItem : INotifyPropertyChanged
{
    private static readonly SolidColorBrush GreenFg = HexBrush("#15803D");
    private static readonly SolidColorBrush GreenBg = HexBrush("#DCFCE7");
    private static readonly SolidColorBrush OrangeFg = HexBrush("#C2410C");
    private static readonly SolidColorBrush OrangeBg = HexBrush("#FFEDD5");
    private static readonly SolidColorBrush PurpleFg = HexBrush("#6D28D9");
    private static readonly SolidColorBrush PurpleBg = HexBrush("#EDE9FE");
    private static readonly SolidColorBrush BlueFg = HexBrush("#1D4ED8");
    private static readonly SolidColorBrush BlueBg = HexBrush("#DBEAFE");
    private static readonly SolidColorBrush GrayFg = HexBrush("#4B5563");
    private static readonly SolidColorBrush GrayBg = HexBrush("#E5E7EB");

    private readonly Action<AppRowItem, bool> _selectionChanged;
    private bool _isSelected;
    private JobPhase? _phase;
    private ImageSource? _icon;

    public AppRow Row { get; }
    public string DeviceWord { get; }
    public bool ShowAccount { get; }
    public bool IsSignedIn { get; }

    public AppRowItem(AppRow row, string deviceWord, bool showAccount, bool isSignedIn, JobPhase? phase,
        Action<AppRowItem, bool> selectionChanged)
    {
        Row = row;
        DeviceWord = deviceWord;
        ShowAccount = showAccount;
        IsSignedIn = isSignedIn;
        _phase = phase;
        _selectionChanged = selectionChanged;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    public bool IsSelected
    {
        get => _isSelected;
        set
        {
            if (_isSelected == value) return;
            _isSelected = value;
            OnPropertyChanged();
            _selectionChanged(this, value);
        }
    }

    public string Name => Row.Name;
    public string Initial =>
        string.IsNullOrWhiteSpace(Row.Name) ? "?" : Row.Name.Trim()[..1].ToUpperInvariant();

    public string VersionText
    {
        get
        {
            var version = Row.TargetVersion ?? Row.InstalledVersion;
            return string.IsNullOrEmpty(version) ? "" : $"v{version}";
        }
    }
    public Visibility VersionVisibility => VersionText.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    public string SizeText => Row.Library is { Size: > 0 } entry ? Strings.ByteText(entry.Size) : "";
    public Visibility SizeVisibility => SizeText.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    public string BundleLine
    {
        get
        {
            var parts = new List<string>();
            if (!string.IsNullOrEmpty(Row.BundleId)) parts.Add(Row.BundleId!);
            if (ShowAccount && !string.IsNullOrEmpty(Row.AccountEmail)) parts.Add(Row.AccountEmail!);
            return string.Join(" · ", parts);
        }
    }

    public string StateText => Row.State.Kind switch
    {
        RowStateKind.Installed => Strings.RowInstalled(Row.State.InstalledVersion ?? "", DeviceWord),
        RowStateKind.UpdateAvailable => Strings.RowUpdate(Row.State.InstalledVersion ?? "", Row.State.TargetVersion ?? "", DeviceWord),
        RowStateKind.NewerOnDevice => Strings.RowNewer(Row.State.InstalledVersion ?? "", DeviceWord),
        RowStateKind.InLibrary => Strings.RowInLibrary,
        _ => Strings.RowNotDownloaded,
    };

    public Brush StateForeground => Row.State.Kind switch
    {
        RowStateKind.Installed => GreenFg,
        RowStateKind.UpdateAvailable => OrangeFg,
        RowStateKind.NewerOnDevice => PurpleFg,
        RowStateKind.InLibrary => BlueFg,
        _ => GrayFg,
    };

    public Brush StateBackground => Row.State.Kind switch
    {
        RowStateKind.Installed => GreenBg,
        RowStateKind.UpdateAvailable => OrangeBg,
        RowStateKind.NewerOnDevice => PurpleBg,
        RowStateKind.InLibrary => BlueBg,
        _ => GrayBg,
    };

    public string OutdatedText =>
        Row.LibraryIsOutdated && Row.Library != null && !string.IsNullOrEmpty(Row.Purchase?.Version)
            ? Strings.LibraryOutdatedNote(Row.Library.Version, Row.Purchase!.Version!)
            : "";
    public Visibility OutdatedVisibility => OutdatedText.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    public string OrphanText => !Row.IsInActivePurchases && IsSignedIn ? Strings.OrphanNote : "";
    public Visibility OrphanVisibility => OrphanText.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    public string HiddenNote
    {
        get
        {
            if (!Row.IsHiddenPurchase) return "";
            var missing = string.IsNullOrEmpty(Row.BundleId) ||
                          string.IsNullOrEmpty(Row.Purchase?.Version?.Trim());
            return Strings.HiddenStoreNote(missing);
        }
    }
    public Visibility HiddenNoteVisibility => HiddenNote.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    public string PhaseText => _phase == null ? "" : Strings.PhaseText(_phase);
    public Visibility PhaseVisibility => _phase == null ? Visibility.Collapsed : Visibility.Visible;

    public bool HasLog => _phase is FailedPhase f && !string.IsNullOrEmpty(f.Log);

    public string ActionLabel
    {
        get
        {
            if (HasLog) return Strings.Log;
            return Row.State.Kind switch
            {
                RowStateKind.Installed or RowStateKind.NewerOnDevice => "",
                RowStateKind.UpdateAvailable => Strings.Update,
                _ => Strings.Install,
            };
        }
    }
    public Visibility ActionVisibility => ActionLabel.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    public string RefreshHeader =>
        Row.LibraryIsOutdated && !string.IsNullOrEmpty(Row.Purchase?.Version)
            ? Strings.RefreshLibraryAction(Row.Purchase!.Version!)
            : "";
    public Visibility RefreshVisibility => RefreshHeader.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    public Visibility RevealVisibility => Row.Library != null ? Visibility.Visible : Visibility.Collapsed;
    public Visibility DeleteVisibility => Row.Library != null ? Visibility.Visible : Visibility.Collapsed;
    public Visibility LogVisibility => HasLog ? Visibility.Visible : Visibility.Collapsed;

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

    public void UpdatePhase(JobPhase? phase)
    {
        _phase = phase;
        OnPropertyChanged(nameof(PhaseText));
        OnPropertyChanged(nameof(PhaseVisibility));
        OnPropertyChanged(nameof(HasLog));
        OnPropertyChanged(nameof(ActionLabel));
        OnPropertyChanged(nameof(ActionVisibility));
        OnPropertyChanged(nameof(LogVisibility));
    }

    private static SolidColorBrush HexBrush(string hex)
    {
        var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex));
        brush.Freeze();
        return brush;
    }
}
