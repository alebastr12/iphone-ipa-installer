using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net.Http;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using IPAInstaller.Core;
using Microsoft.Win32;

namespace IPAInstaller.App;

public partial class MainWindow : Window
{
    private readonly string _helpersDir;
    private readonly string _dataRoot;
    private readonly LibraryStore _store;
    private readonly SettingsStore _settingsStore;
    private readonly EngineServer _server;
    private readonly UpdateService _updateService = new();
    private readonly DispatcherTimer _deviceTimer;
    private readonly ObservableCollection<AppRowItem> _items = new();
    private readonly Dictionary<string, AppRowItem> _itemsById = new();
    private readonly ObservableCollection<RecoveryItem> _recoveryItems = new();
    private readonly List<OffloadedApp> _offloadedApps = new();
    private readonly Dictionary<string, bool> _storeAvailability = new();
    private readonly HashSet<string> _storeLookupAttempted = new(StringComparer.OrdinalIgnoreCase);
    private readonly HttpClient _storeHttp = new() { Timeout = TimeSpan.FromSeconds(12) };
    private bool _offloadedLoading;
    private bool _offloadedRefreshQueued;
    private string? _offloadedError;
    private List<RecoveryCandidate> _recoveryCandidates = new();
    private readonly HashSet<string> _selectedRecoveryIds = new(StringComparer.OrdinalIgnoreCase);
    private int _activeTabIndex;

    private AppSettings _settings;
    private IEngineClient? _engine;
    private DeviceService? _deviceService;
    private EngineStatus? _status;
    private List<DeviceInfo> _devices = new();
    private DeviceInfo? _device;
    private Dictionary<string, string> _installedVersions = new(StringComparer.Ordinal);
    private Dictionary<string, List<PurchaseItem>> _purchasesByAccount = new();
    private Dictionary<string, LibraryEntry> _library = new();
    private List<AppRow> _rows = new();
    private HashSet<string> _selectedIds = new();
    private Dictionary<string, JobPhase> _jobPhases = new();
    private QueueSummary? _queueSummary;
    private bool _isQueueRunning;
    private CancellationTokenSource? _queueCts;
    private List<string> _queueRowIds = new();
    private int _progressTotal;
    private int _progressIndex;
    private string _progressName = "";
    private string _progressStage = "";
    private string? _accountFilter;
    private bool _isRefreshingPurchases;
    private DateTime? _lastPurchasesRefresh;
    private string? _bannerMessage;
    private bool _bannerIsError;
    private UpdateInfo? _updateInfo;
    private bool _isUpdating;
    private readonly List<string> _lastErrors = new();
    private readonly HashSet<string> _iconAttempted = new();
    private bool _engineReady;
    private bool _devicesRefreshing;
    private bool _uiInitialized;
    private bool _suppressFilterEvents;

    public MainWindow()
    {
        InitializeComponent();
        _helpersDir = Environment.GetEnvironmentVariable("IPA_INSTALLER_HELPERS")
                      ?? Path.Combine(AppContext.BaseDirectory, "Helpers");
        _dataRoot = Environment.GetEnvironmentVariable("IPA_INSTALLER_DATA")
                    ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "IPA Installer");
        _store = new LibraryStore(_dataRoot);
        _settingsStore = new SettingsStore(Path.Combine(_dataRoot, "settings.json"));
        _settings = _settingsStore.Load();
        _accountFilter = _settings.SelectedAccountId;
        _server = new EngineServer(_helpersDir);
        _deviceTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
        _deviceTimer.Tick += async (_, _) => await PollTickAsync();
        AppsList.ItemsSource = _items;
        RecoveryList.ItemsSource = _recoveryItems;
        _activeTabIndex = 0;
        _suppressFilterEvents = true;
        if (StoreFilterCombo.Items[0] is ComboBoxItem activeItem) activeItem.Content = Strings.FilterAll;
        if (StoreFilterCombo.Items[1] is ComboBoxItem hiddenItem) hiddenItem.Content = Strings.FilterRemoved;
        StoreFilterCombo.SelectedIndex = 0;
        StateFilterCombo.SelectedIndex = 0;
        _suppressFilterEvents = false;
        // По умолчанию открываем вкладку «Восстановление».
        _activeTabIndex = 1;
        MainTabs.SelectedIndex = 1;
        FilterBar.Visibility = Visibility.Collapsed;
        _uiInitialized = true;
    }

    public bool IsMainContentVisible => MainContent.Visibility == Visibility.Visible;
    public bool IsFailureVisible => FailurePanel.Visibility == Visibility.Visible;
    public string FailureMessage => EngineFailureText.Text;

    private string CurrentVersion
    {
        get
        {
            var v = Assembly.GetExecutingAssembly().GetName().Version ?? new Version(0, 5, 0);
            return $"{v.Major}.{v.Minor}.{v.Build}";
        }
    }

    private List<EngineAccount> SignedInAccounts => _status?.SignedInAccounts ?? new List<EngineAccount>();
    private bool IsSignedIn => SignedInAccounts.Count > 0;
    private bool HasMultipleAccounts => SignedInAccounts.Count > 1;
    private string DeviceWord => Strings.DeviceWord(_device);

    // MARK: - Lifecycle

    private async void Window_Loaded(object sender, RoutedEventArgs e)
    {
        await StartEngineAndLoadAsync();
    }

    private void Window_Closing(object? sender, CancelEventArgs e)
    {
        _deviceTimer.Stop();
        try { _queueCts?.Cancel(); } catch { }
        _server.Dispose();
        (_engine as IDisposable)?.Dispose();
    }

    private void ShowStarting()
    {
        StartingPanel.Visibility = Visibility.Visible;
        FailurePanel.Visibility = Visibility.Collapsed;
        MainContent.Visibility = Visibility.Collapsed;
    }

    private void ShowFailure(string message)
    {
        StartingPanel.Visibility = Visibility.Collapsed;
        MainContent.Visibility = Visibility.Collapsed;
        FailurePanel.Visibility = Visibility.Visible;
        EngineFailureText.Text = message;
    }

    private async Task StartEngineAndLoadAsync()
    {
        ShowStarting();
        _engineReady = false;
        _deviceTimer.Stop();
        try
        {
            var baseUrl = await _server.StartAsync();
            _engine = new EngineClient(baseUrl);
            _deviceService = new DeviceService(new ProcessRunner(), Path.Combine(_helpersDir, "tools"));
            _store.CleanDownloads();
            _library = await _store.LoadAsync();
            _installedVersions = new Dictionary<string, string>(StringComparer.Ordinal);
            _status = null;
            await RefreshStatusAsync();
            await RefreshDevicesAsync();
            await RefreshInstalledAsync();
            if (IsSignedIn) await RefreshPurchasesAsync(false);
            else RebuildRows();
            _engineReady = true;
            MainContent.Visibility = Visibility.Visible;
            StartingPanel.Visibility = Visibility.Collapsed;
            FailurePanel.Visibility = Visibility.Collapsed;
            UpdateHeader();
            UpdateQueueUi();
            UpdateRecoveryUi();
            _deviceTimer.Start();
            _ = RefreshOffloadedAsync();
            _ = CheckForUpdatesAsync(true);
        }
        catch (Exception ex)
        {
            _engineReady = false;
            ShowFailure(ex.Message);
        }
    }

    private async void RetryEngineButton_Click(object sender, RoutedEventArgs e)
    {
        (_engine as IDisposable)?.Dispose();
        _engine = null;
        _server.Stop();
        await StartEngineAndLoadAsync();
    }

    private async Task PollTickAsync()
    {
        if (!_engineReady || _engine == null) return;
        if (_status == null)
        {
            await RefreshStatusAsync();
            if (IsSignedIn && _purchasesByAccount.Count == 0)
                await RefreshPurchasesAsync(false);
        }
        await RefreshDevicesAsync();
    }

    // MARK: - Header

    private void UpdateHeader()
    {
        var accounts = SignedInAccounts;
        if (HasMultipleAccounts)
        {
            var selected = _accountFilter == null ? null : accounts.FirstOrDefault(a => a.Id == _accountFilter);
            AccountText.Text = selected?.Email ?? $"{accounts.Count} аккаунта";
        }
        else
        {
            AccountText.Text = accounts.FirstOrDefault()?.Email ?? Strings.SignIn;
        }
        AccountButton.IsEnabled = _engineReady;
        DeviceButton.IsEnabled = _engineReady && !_isQueueRunning;
        if (_device == null)
        {
            DeviceIconText.Text = "📵";
            DeviceNameText.Text = Strings.NoDevice;
            DeviceSubtitleText.Text = Strings.NoDeviceHint;
        }
        else
        {
            DeviceIconText.Text = DeviceWord == "iPad" ? "📲" : "📱";
            DeviceNameText.Text = _device.Name;
            var parts = new List<string>();
            if (!string.IsNullOrEmpty(_device.ProductVersion)) parts.Add($"iOS {_device.ProductVersion}");
            parts.Add(_device.Transport == DeviceTransport.Network ? "Wi-Fi" : "USB");
            if (_device.BatteryPercent is int pct) parts.Add($"заряд {pct}%");
            DeviceSubtitleText.Text = string.Join(" · ", parts);
        }
        UpdateStateFilterLabel();
    }

    private void UpdateStoreFilterLabel()
    {
        if (!_uiInitialized || StoreFilterCombo.Items.Count < 2) return;
        var selected = StoreFilterCombo.SelectedIndex;
        var hiddenCount = _rows.Count(r => r.IsHiddenPurchase);
        if (StoreFilterCombo.Items[1] is ComboBoxItem item)
            item.Content = hiddenCount > 0 ? $"{Strings.FilterRemoved} ({hiddenCount})" : Strings.FilterRemoved;
        _suppressFilterEvents = true;
        StoreFilterCombo.SelectedIndex = selected;
        _suppressFilterEvents = false;
    }

    private void UpdateStateFilterLabel()
    {
        if (!_uiInitialized || StateFilterCombo.Items.Count < 2) return;
        var selected = StateFilterCombo.SelectedIndex;
        if (StateFilterCombo.Items[1] is ComboBoxItem item)
            item.Content = Strings.FilterNotInstalled(DeviceWord);
        _suppressFilterEvents = true;
        StateFilterCombo.SelectedIndex = selected;
        _suppressFilterEvents = false;
    }

    private void ShowBanner(string message, bool isError)
    {
        if (string.IsNullOrEmpty(message))
        {
            ClearBanner();
            return;
        }
        _bannerMessage = message;
        _bannerIsError = isError;
        BannerText.Text = message;
        BannerBorder.Background = (Brush)FindResource(isError ? "DangerBackground" : "SuccessBackground");
        BannerText.Foreground = (Brush)FindResource(isError ? "Danger" : "Success");
        BannerBorder.Visibility = Visibility.Visible;
    }

    private void ClearBanner()
    {
        _bannerMessage = null;
        _bannerIsError = false;
        BannerBorder.Visibility = Visibility.Collapsed;
    }

    private void BannerCloseButton_Click(object sender, RoutedEventArgs e) => ClearBanner();

    private void RecordError(string message)
    {
        if (string.IsNullOrWhiteSpace(message)) return;
        if (!_lastErrors.Contains(message))
        {
            _lastErrors.Add(message);
            if (_lastErrors.Count > 20) _lastErrors.RemoveRange(0, _lastErrors.Count - 20);
        }
    }

    // MARK: - Menus

    private void DeviceButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning) return;
        var menu = new ContextMenu();
        foreach (var candidate in _devices)
        {
            var device = candidate;
            var header = (device.Udid == _device?.Udid ? "✓ " : "") + DeviceMenuTitle(device);
            var item = new MenuItem { Header = header };
            item.Click += async (_, _) => await SelectDeviceAsync(device);
            menu.Items.Add(item);
        }
        if (_devices.Count == 0)
            menu.Items.Add(new MenuItem { Header = Strings.NoDevice, IsEnabled = false });
        menu.Items.Add(new Separator());
        var refresh = new MenuItem { Header = Strings.Refresh, IsEnabled = !_isQueueRunning };
        refresh.Click += async (_, _) =>
        {
            await RefreshDevicesAsync();
            await RefreshInstalledAsync();
            RebuildRows();
            _ = RefreshOffloadedAsync();
        };
        menu.Items.Add(refresh);
        OpenMenu(menu, DeviceButton);
    }

    private string DeviceMenuTitle(DeviceInfo device)
    {
        var parts = new List<string> { device.Name };
        if (!string.IsNullOrEmpty(device.ProductVersion)) parts.Add($"iOS {device.ProductVersion}");
        parts.Add(device.Transport == DeviceTransport.Network ? "Wi-Fi" : "USB");
        if (device.BatteryPercent is int pct) parts.Add($"{pct}%");
        return string.Join(" · ", parts);
    }

    private void AccountButton_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu();
        if (IsSignedIn)
        {
            foreach (var account in SignedInAccounts)
            {
                var id = account.Id;
                var header = (HasMultipleAccounts && _accountFilter == account.Id ? "✓ " : "") + account.Email;
                var item = new MenuItem { Header = header, IsEnabled = HasMultipleAccounts && !_isQueueRunning };
                item.Click += (_, _) => SetAccountFilter(_accountFilter == id ? null : id);
                menu.Items.Add(item);
            }
            menu.Items.Add(new Separator());
            var add = new MenuItem { Header = Strings.AddAccount, IsEnabled = !_isQueueRunning };
            add.Click += async (_, _) => await ShowSignInAsync();
            menu.Items.Add(add);
            var refresh = new MenuItem { Header = Strings.RefreshPurchases, IsEnabled = !_isRefreshingPurchases && !_isQueueRunning };
            refresh.Click += async (_, _) => await RefreshPurchasesAsync(true);
            menu.Items.Add(refresh);
            menu.Items.Add(new Separator());
            var signOut = new MenuItem { Header = Strings.SignOut, IsEnabled = !_isQueueRunning };
            foreach (var account in SignedInAccounts)
            {
                var id = account.Id;
                var child = new MenuItem { Header = account.Email };
                child.Click += async (_, _) => await SignOutAsync(id);
                signOut.Items.Add(child);
            }
            menu.Items.Add(signOut);
        }
        else
        {
            var signIn = new MenuItem { Header = Strings.SignIn };
            signIn.Click += async (_, _) => await ShowSignInAsync();
            menu.Items.Add(signIn);
        }
        menu.Items.Add(new Separator());
        var updates = new MenuItem { Header = Strings.CheckUpdates };
        updates.Click += async (_, _) => await CheckForUpdatesAsync(false);
        menu.Items.Add(updates);
        OpenMenu(menu, AccountButton);
    }

    private void OpenMenu(ContextMenu menu, FrameworkElement target)
    {
        menu.PlacementTarget = target;
        menu.Placement = PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    private async Task ShowSignInAsync()
    {
        if (_engine == null) return;
        var dialog = new SignInWindow(_engine) { Owner = this };
        if (dialog.ShowDialog() == true)
        {
            await RefreshStatusAsync();
            await RefreshPurchasesAsync(true);
            RebuildRows();
            UpdateHeader();
        }
    }

    private async Task SignOutAsync(string accountId)
    {
        if (_engine == null) return;
        try
        {
            await _engine.RevokeAsync(accountId);
            await RefreshStatusAsync();
            _purchasesByAccount.Remove(accountId);
            if (_accountFilter == accountId) _accountFilter = null;
            if (!HasMultipleAccounts)
            {
                _accountFilter = null;
                if (_settings.SelectedAccountId != null)
                {
                    _settings.SelectedAccountId = null;
                    _settingsStore.Save(_settings);
                }
            }
            if (!IsSignedIn) _lastPurchasesRefresh = null;
            RebuildRows();
            UpdateHeader();
        }
        catch (Exception ex)
        {
            var message = ErrorText.LogoutMessage(ex.Message);
            ShowBanner(message, true);
            RecordError(message);
        }
    }

    private void SetAccountFilter(string? id)
    {
        _accountFilter = id;
        _settings.SelectedAccountId = id;
        _settingsStore.Save(_settings);
        UpdateAccountFilterCombo();
        UpdateHeader();
        ApplyFilters();
        UpdateQueueUi();
    }

    private void UpdateAccountFilterCombo()
    {
        if (!_uiInitialized) return;
        _suppressFilterEvents = true;
        AccountFilterCombo.Items.Clear();
        var accounts = SignedInAccounts;
        if (accounts.Count > 1)
        {
            AccountFilterCombo.Visibility = Visibility.Visible;
            AccountFilterCombo.Items.Add(new ComboBoxItem { Content = Strings.FilterAllAccounts });
            foreach (var account in accounts)
                AccountFilterCombo.Items.Add(new ComboBoxItem { Content = account.Email });
            if (_accountFilter == null)
            {
                AccountFilterCombo.SelectedIndex = 0;
            }
            else
            {
                var index = accounts.FindIndex(a => a.Id == _accountFilter);
                AccountFilterCombo.SelectedIndex = index >= 0 ? index + 1 : 0;
            }
        }
        else
        {
            AccountFilterCombo.Visibility = Visibility.Collapsed;
            AccountFilterCombo.SelectedIndex = -1;
        }
        _suppressFilterEvents = false;
    }

    // MARK: - Devices & accounts

    private async Task RefreshStatusAsync()
    {
        if (_engine == null) return;
        try
        {
            _status = await _engine.StatusAsync();
        }
        catch (Exception ex)
        {
            var message = $"Не удалось получить данные аккаунта: {ex.Message}";
            ShowBanner(message, true);
            RecordError(message);
        }
        UpdateHeader();
    }

    private async Task RefreshDevicesAsync()
    {
        if (_engine == null || _devicesRefreshing) return;
        _devicesRefreshing = true;
        try
        {
            var devices = await _engine.DevicesAsync();
            _devices = devices;
            var previousUdid = _device?.Udid;
            var previousTransport = _device?.Transport;
            DeviceInfo? chosen = null;
            if (previousUdid != null) chosen = devices.FirstOrDefault(d => d.Udid == previousUdid);
            if (chosen == null && !string.IsNullOrEmpty(_settings.SelectedDeviceUdid))
                chosen = devices.FirstOrDefault(d => d.Udid == _settings.SelectedDeviceUdid);
            chosen ??= devices.FirstOrDefault(d => d.Usb == true) ?? devices.FirstOrDefault();
            _device = chosen;
            if (chosen != null && _settings.SelectedDeviceUdid != chosen.Udid)
            {
                _settings.SelectedDeviceUdid = chosen.Udid;
                _settingsStore.Save(_settings);
            }
            UpdateHeader();
            if (chosen?.Udid != previousUdid || chosen?.Transport != previousTransport)
            {
                await RefreshInstalledAsync();
                RebuildRows();
                _ = RefreshOffloadedAsync();
            }
        }
        catch (Exception ex)
        {
            RecordError(ex.Message);
        }
        finally
        {
            _devicesRefreshing = false;
        }
    }

    private async Task SelectDeviceAsync(DeviceInfo info)
    {
        if (_isQueueRunning) return;
        _device = info;
        _settings.SelectedDeviceUdid = info.Udid;
        _settingsStore.Save(_settings);
        UpdateHeader();
        await RefreshInstalledAsync();
        RebuildRows();
        _ = RefreshOffloadedAsync();
    }

    private async Task RefreshInstalledAsync()
    {
        if (_device == null || _deviceService == null)
        {
            _installedVersions = new Dictionary<string, string>(StringComparer.Ordinal);
            return;
        }
        try
        {
            var apps = await _deviceService.InstalledAppsAsync(_device.Udid, _device.Transport);
            var map = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (var app in apps) map.TryAdd(app.BundleId, app.Version);
            _installedVersions = map;
        }
        catch (Exception ex)
        {
            RecordError(ex.Message);
            _installedVersions = new Dictionary<string, string>(StringComparer.Ordinal);
        }
    }

    private async Task RefreshPurchasesAsync(bool refresh)
    {
        if (_engine == null)
        {
            _purchasesByAccount.Clear();
            RebuildRows();
            return;
        }
        var accounts = SignedInAccounts;
        if (accounts.Count == 0)
        {
            _purchasesByAccount.Clear();
            RebuildRows();
            return;
        }
        _isRefreshingPurchases = true;
        var newMap = new Dictionary<string, List<PurchaseItem>>();
        string? firstError = null;
        DateTime? latestFetched = null;
        foreach (var account in accounts)
        {
            try
            {
                var response = await _engine.PurchasesAsync(account.Id, refresh);
                newMap[account.Id] = response.Items;
                if (response.FetchedAt is double ts)
                {
                    var date = DateTimeOffset.FromUnixTimeSeconds((long)ts).LocalDateTime;
                    if (latestFetched == null || date > latestFetched) latestFetched = date;
                }
            }
            catch (Exception ex)
            {
                firstError ??= ex.Message;
                if (_purchasesByAccount.TryGetValue(account.Id, out var existing))
                    newMap[account.Id] = existing;
            }
        }
        _purchasesByAccount = newMap;
        if (latestFetched != null) _lastPurchasesRefresh = latestFetched;
        if (firstError != null)
        {
            var message = ErrorText.PurchasesMessage(firstError);
            ShowBanner(message, true);
            RecordError(message);
        }
        else if (_bannerMessage != null && _bannerIsError && _bannerMessage.Contains("покупок"))
        {
            ClearBanner();
        }
        _isRefreshingPurchases = false;
        RebuildRows();
        // Покупки могли загрузиться после первого запроса списка снятых приложений.
        _ = RefreshOffloadedAsync();
    }

    // MARK: - Rows and filters

    private void RebuildRows()
    {
        var accounts = SignedInAccounts;
        var accountPurchases = accounts
            .Select(a => new AccountPurchases(a.Id, a.Email,
                _purchasesByAccount.TryGetValue(a.Id, out var list) ? list : new List<PurchaseItem>()))
            .ToList();
        _rows = RowBuilder.Build(accountPurchases, _library, _installedVersions, IsSignedIn);
        _selectedIds.IntersectWith(_rows.Select(r => r.Id));
        UpdateStoreFilterLabel();
        EnsureAccountFilter(accounts);
        ApplyFilters();
        UpdateHeader();
        UpdateQueueUi();
    }

    private void EnsureAccountFilter(List<EngineAccount> accounts)
    {
        var ids = accounts.Select(a => a.Id).ToHashSet();
        if (accounts.Count > 1)
        {
            if (_accountFilter != null && !ids.Contains(_accountFilter))
            {
                _accountFilter = null;
                _settings.SelectedAccountId = null;
                _settingsStore.Save(_settings);
            }
            if (_accountFilter == null && !string.IsNullOrEmpty(_settings.SelectedAccountId))
            {
                if (ids.Contains(_settings.SelectedAccountId))
                    _accountFilter = _settings.SelectedAccountId;
                else
                {
                    _settings.SelectedAccountId = null;
                    _settingsStore.Save(_settings);
                }
            }
        }
        else
        {
            _accountFilter = null;
            if (_settings.SelectedAccountId != null)
            {
                _settings.SelectedAccountId = null;
                _settingsStore.Save(_settings);
            }
        }
        UpdateAccountFilterCombo();
    }

    private void SearchBox_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (!_uiInitialized) return;
        SearchPlaceholder.Visibility = SearchBox.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        ApplyFilters();
    }

    private void FilterCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_uiInitialized || _suppressFilterEvents) return;
        if (sender == AccountFilterCombo)
        {
            var accounts = SignedInAccounts;
            var index = AccountFilterCombo.SelectedIndex;
            if (index <= 0) SetAccountFilter(null);
            else if (index - 1 < accounts.Count) SetAccountFilter(accounts[index - 1].Id);
            return;
        }
        ApplyFilters();
        UpdateQueueUi();
    }

    private void ApplyFilters()
    {
        if (!_uiInitialized) return;
        var deviceWord = DeviceWord;
        var showAccount = HasMultipleAccounts;
        var isSignedIn = IsSignedIn;
        var search = SearchBox.Text.Trim().ToLowerInvariant();
        var storeScope = StoreFilterCombo.SelectedIndex == 1 ? StoreScope.Hidden : StoreScope.Active;
        var stateIndex = Math.Max(0, StateFilterCombo.SelectedIndex);

        var visible = new List<AppRowItem>();
        foreach (var row in _rows)
        {
            if (_accountFilter != null && row.AccountId != _accountFilter) continue;
            if (!RowFilter.MatchesStore(row, storeScope)) continue;
            var skipByState = stateIndex switch
            {
                1 => row.InstalledVersion != null,
                2 => row.State.Kind != RowStateKind.UpdateAvailable,
                3 => row.State.Kind != RowStateKind.InLibrary,
                4 => row.State.Kind != RowStateKind.NotDownloaded,
                _ => false,
            };
            if (skipByState) continue;
            if (search.Length > 0)
            {
                var haystack = $"{row.Name} {row.BundleId} {row.AccountEmail}".ToLowerInvariant();
                if (!haystack.Contains(search)) continue;
            }
            var item = new AppRowItem(row, deviceWord, showAccount, isSignedIn,
                _jobPhases.TryGetValue(row.Id, out var phase) ? phase : null, OnItemSelectionChanged);
            if (_selectedIds.Contains(row.Id)) item.IsSelected = true;
            visible.Add(item);
        }
        _items.Clear();
        _itemsById.Clear();
        foreach (var item in visible)
        {
            _items.Add(item);
            _itemsById[item.Row.Id] = item;
        }
        foreach (var item in visible) _ = LoadIconAsync(item);
        UpdateEmptyState();
        UpdateSelectionUi();
    }

    private void UpdateEmptyState()
    {
        if (_items.Count > 0)
        {
            EmptyStatePanel.Visibility = Visibility.Collapsed;
            return;
        }
        EmptyStatePanel.Visibility = Visibility.Visible;
        if (!IsSignedIn && _library.Count == 0)
        {
            EmptyTitleText.Text = Strings.OnboardingTitle;
            EmptySubtitleText.Text = Strings.OnboardingSubtitle;
        }
        else if (IsSignedIn && _library.Count == 0 &&
                 SignedInAccounts.All(a => !_purchasesByAccount.TryGetValue(a.Id, out var list) || list.Count == 0))
        {
            EmptyTitleText.Text = Strings.EmptyPurchases;
            EmptySubtitleText.Text = "";
        }
        else if (_rows.Count == 0)
        {
            EmptyTitleText.Text = Strings.EmptyLibrary;
            EmptySubtitleText.Text = "";
        }
        else
        {
            EmptyTitleText.Text = Strings.NothingFound;
            EmptySubtitleText.Text = StoreFilterCombo.SelectedIndex == 0 && _rows.Any(r => r.IsHiddenPurchase)
                ? Strings.HiddenFilterHint
                : "";
        }
    }

    private void OnItemSelectionChanged(AppRowItem item, bool selected)
    {
        if (selected) _selectedIds.Add(item.Row.Id);
        else _selectedIds.Remove(item.Row.Id);
        UpdateSelectionUi();
    }

    private void UpdateSelectionUi()
    {
        if (!_uiInitialized) return;
        InstallSelectedButton.Content = Strings.InstallSelected(_selectedIds.Count);
        InstallSelectedButton.IsEnabled = !_isQueueRunning && _selectedIds.Count > 0 && _device != null;
    }

    private static readonly SemaphoreSlim IconFetchGate = new(4, 4);

    private async Task LoadIconAsync(AppRowItem item)
    {
        var bundleId = item.Row.BundleId;
        if (string.IsNullOrEmpty(bundleId)) return;
        try
        {
            string? path = null;
            if (!string.IsNullOrEmpty(item.Row.Library?.IconFile))
            {
                var candidate = Path.Combine(_store.IconsDirectory, item.Row.Library.IconFile!);
                if (File.Exists(candidate)) path = candidate;
            }
            if (path == null)
            {
                var cached = Path.Combine(_store.IconsDirectory, $"{bundleId}.png");
                if (File.Exists(cached)) path = cached;
                else if (_iconAttempted.Add(bundleId!))
                {
                    await IconFetchGate.WaitAsync();
                    try
                    {
                        path = await IconLoader.FetchAsync(bundleId!, _store.IconsDirectory);
                    }
                    finally
                    {
                        IconFetchGate.Release();
                    }
                }
            }
            if (path == null || !File.Exists(path)) return;
            var bitmap = LoadBitmap(path);
            if (bitmap != null && _itemsById.TryGetValue(item.Row.Id, out var current) && ReferenceEquals(current, item))
                item.Icon = bitmap;
        }
        catch
        {
            // иконка необязательна
        }
    }

    private static BitmapImage? LoadBitmap(string path)
    {
        try
        {
            var bitmap = new BitmapImage();
            bitmap.BeginInit();
            bitmap.CacheOption = BitmapCacheOption.OnLoad;
            bitmap.DecodePixelWidth = 80;
            bitmap.UriSource = new Uri(path);
            bitmap.EndInit();
            bitmap.Freeze();
            return bitmap;
        }
        catch
        {
            return null;
        }
    }

    // MARK: - Selection buttons

    private void MarkNotInstalledButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning) return;
        foreach (var item in _items.Where(i => i.Row.InstalledVersion == null))
            item.IsSelected = true;
    }

    private void SelectAllButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning) return;
        foreach (var item in _items) item.IsSelected = true;
    }

    private void ClearSelectionButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning) return;
        foreach (var item in _items) item.IsSelected = false;
        _selectedIds.Clear();
        UpdateSelectionUi();
    }

    // MARK: - Actions on rows

    private async void RowActionButton_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is not AppRowItem item) return;
        if (_jobPhases.TryGetValue(item.Row.Id, out var phase) && phase is FailedPhase failed && !string.IsNullOrEmpty(failed.Log))
        {
            ShowLog(item.Row.Name, failed.Log);
            return;
        }
        await StartQueueAsync(new[] { item.Row });
    }

    private async void InstallSelectedButton_Click(object sender, RoutedEventArgs e)
    {
        var rows = _rows.Where(r => _selectedIds.Contains(r.Id)).ToList();
        if (rows.Count == 0) return;
        await StartQueueAsync(rows);
    }

    private void ContextRefreshLibrary_Click(object sender, RoutedEventArgs e)
    {
        var item = ItemFromMenuItem(sender);
        if (item != null) _ = RefreshLibraryIpaAsync(item.Row);
    }

    private void ContextReveal_Click(object sender, RoutedEventArgs e)
    {
        var item = ItemFromMenuItem(sender);
        var entry = item?.Row.Library;
        if (entry == null) return;
        try
        {
            var path = _store.IpaPath(entry);
            if (File.Exists(path))
                Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
            else if (Directory.Exists(_store.AppsDirectory))
                Process.Start(new ProcessStartInfo("explorer.exe", $"\"{_store.AppsDirectory}\"") { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            RecordError(ex.Message);
        }
    }

    private void ContextCopyBundle_Click(object sender, RoutedEventArgs e)
    {
        var item = ItemFromMenuItem(sender);
        var bundleId = item?.Row.BundleId;
        if (string.IsNullOrEmpty(bundleId)) return;
        try
        {
            Clipboard.SetText(bundleId!);
            ShowBanner("Bundle ID скопирован в буфер обмена.", false);
        }
        catch
        {
            // буфер обмена занят
        }
    }

    private async void ContextDelete_Click(object sender, RoutedEventArgs e)
    {
        var item = ItemFromMenuItem(sender);
        var entry = item?.Row.Library;
        if (entry == null || _isQueueRunning) return;
        var result = MessageBox.Show(this, Strings.DeleteConfirmMessage(entry.Name), Strings.DeleteConfirmTitle,
            MessageBoxButton.OKCancel, MessageBoxImage.Warning);
        if (result != MessageBoxResult.OK) return;
        try
        {
            await _store.RemoveEntryAsync(entry.BundleId);
            _library = await _store.LoadAsync();
            RebuildRows();
            ShowBanner(Strings.DeletedFromLibrary(entry.Name), false);
        }
        catch (Exception ex)
        {
            ShowBanner($"Не удалось удалить IPA: {ex.Message}", true);
            RecordError(ex.Message);
        }
    }

    private void ContextLog_Click(object sender, RoutedEventArgs e)
    {
        var item = ItemFromMenuItem(sender);
        if (item != null && _jobPhases.TryGetValue(item.Row.Id, out var phase) && phase is FailedPhase failed)
            ShowLog(item.Row.Name, failed.Log);
    }

    private static AppRowItem? ItemFromMenuItem(object sender)
    {
        if (sender is not MenuItem menuItem) return null;
        if (menuItem.DataContext is AppRowItem direct) return direct;
        if (menuItem.Parent is ContextMenu menu && menu.DataContext is AppRowItem fromMenu) return fromMenu;
        return null;
    }

    private void ShowLog(string name, string log)
    {
        var window = new LogWindow(Strings.LogTitlePrefix + name, log) { Owner = this };
        window.ShowDialog();
    }

    // MARK: - Queue

    private async Task StartQueueAsync(IReadOnlyList<AppRow> selectedRows)
    {
        if (_isQueueRunning || _device == null || _engine == null || _deviceService == null || selectedRows.Count == 0) return;
        var activeAccountId = _status?.ActiveAccount?.Id ?? "";
        var requests = new List<InstallRequest>();
        foreach (var row in selectedRows)
        {
            var accountId = row.AccountId ?? activeAccountId;
            if (row.Library == null && string.IsNullOrEmpty(accountId))
            {
                ShowBanner(Strings.SignInRequiredForDownload, true);
                return;
            }
            requests.Add(new InstallRequest(row, accountId, _device.Udid, _device.Transport));
        }
        if (requests.Count == 0) return;

        _isQueueRunning = true;
        _queueSummary = null;
        _jobPhases.Clear();
        foreach (var item in _items) item.UpdatePhase(null);
        ClearBanner();
        _selectedIds.Clear();
        foreach (var item in _items) item.IsSelected = false;
        UpdateSelectionUi();
        _queueRowIds = selectedRows.Select(r => r.Id).ToList();
        _progressTotal = requests.Count;
        _progressIndex = 0;
        _progressName = selectedRows[0].Name;
        _progressStage = "";
        _queueCts = new CancellationTokenSource();
        UpdateHeader();
        UpdateQueueUi();

        var coordinator = new InstallCoordinator(_engine, _deviceService, _store);
        QueueSummary summary;
        try
        {
            summary = await coordinator.RunAsync(requests, update => Dispatcher.BeginInvoke(new Action(() => ApplyUpdate(update))), _queueCts.Token);
        }
        catch (OperationCanceledException)
        {
            summary = new QueueSummary { Cancelled = requests.Count };
        }
        await FinishQueueAsync(summary);
    }

    private async Task FinishQueueAsync(QueueSummary summary)
    {
        _isQueueRunning = false;
        _queueSummary = summary;
        _queueCts?.Dispose();
        _queueCts = null;
        try { _library = await _store.LoadAsync(); } catch { }
        await RefreshInstalledAsync();
        RebuildRows();
        UpdateHeader();
        UpdateQueueUi();
        _ = RefreshOffloadedAsync();
    }

    private void ApplyUpdate(JobUpdate update)
    {
        if (!_isQueueRunning) return;
        if (_jobPhases.TryGetValue(update.RowId, out var existing) &&
            existing is FailedPhase or DonePhase or CancelledPhase)
            return;
        _jobPhases[update.RowId] = update.Phase;
        if (_itemsById.TryGetValue(update.RowId, out var item)) item.UpdatePhase(update.Phase);
        var position = _queueRowIds.IndexOf(update.RowId);
        if (position >= 0)
        {
            _progressIndex = position + 1;
            var row = _rows.FirstOrDefault(r => r.Id == update.RowId);
            if (row != null) _progressName = row.Name;
        }
        _progressStage = Strings.StageShort(update.Phase);
        if (update.Phase is FailedPhase failed) RecordError(failed.Message);
        UpdateQueueUi();
    }

    private void UpdateQueueUi()
    {
        if (!_uiInitialized) return;
        QueueRunningPanel.Visibility = _isQueueRunning ? Visibility.Visible : Visibility.Collapsed;
        if (_isQueueRunning)
        {
            var prefix = _progressTotal > 0 ? $"{_progressIndex}/{_progressTotal} · " : "";
            var name = string.IsNullOrEmpty(_progressName) ? "" : _progressName + ": ";
            QueueProgressText.Text = $"{prefix}{name}{_progressStage}".Trim().TrimEnd(':');
            StopButton.IsEnabled = _queueCts != null && !_queueCts.IsCancellationRequested;
        }
        QueueSummaryPanel.Visibility = !_isQueueRunning && _queueSummary != null ? Visibility.Visible : Visibility.Collapsed;
        if (_queueSummary is { } summary)
        {
            SummaryText.Text = Strings.Summary(summary);
            var failedRows = _rows
                .Where(r => _jobPhases.TryGetValue(r.Id, out var p) && p is FailedPhase)
                .ToList();
            RetryFailedButton.Visibility = failedRows.Count > 0 && _device != null ? Visibility.Visible : Visibility.Collapsed;
            RetryFailedButton.Content = Strings.RetryFailed(failedRows.Count);
            RetryFailedButton.IsEnabled = !_isQueueRunning && _device != null;
            var lines = failedRows
                .Select(r => $"{r.Name}: {(_jobPhases[r.Id] as FailedPhase)?.Message}")
                .Take(5)
                .ToList();
            QueueFailuresText.Text = string.Join("\n", lines);
            QueueFailuresText.Visibility = lines.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        LastRefreshText.Text = _lastPurchasesRefresh is DateTime date
            ? $"Список покупок обновлён: {date:dd.MM.yyyy HH:mm}"
            : "";
        DeviceButton.IsEnabled = _engineReady && !_isQueueRunning;
        if (RecoveryRefreshButton != null)
            RecoveryRefreshButton.IsEnabled = _device != null && !_isQueueRunning && !_offloadedLoading;
        UpdateRecoverySelectionUi();
        UpdateSelectionUi();
        if (InstallSelectedButton != null)
            InstallSelectedButton.Visibility = _activeTabIndex == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void StopButton_Click(object sender, RoutedEventArgs e)
    {
        try { _queueCts?.Cancel(); } catch { }
        StopButton.IsEnabled = false;
        _progressStage = "остановка…";
        UpdateQueueUi();
    }

    private async void RetryFailedButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning || _device == null) return;
        var ids = _rows
            .Where(r => _jobPhases.TryGetValue(r.Id, out var p) && p is FailedPhase)
            .ToList();
        if (ids.Count == 0) return;
        await StartQueueAsync(ids);
    }

    private void SummaryCloseButton_Click(object sender, RoutedEventArgs e)
    {
        _queueSummary = null;
        UpdateQueueUi();
    }

    private async Task RefreshLibraryIpaAsync(AppRow row)
    {
        if (_isQueueRunning || _engine == null || _deviceService == null) return;
        var accountId = row.AccountId ?? _status?.ActiveAccount?.Id ?? "";
        if (string.IsNullOrEmpty(accountId))
        {
            ShowBanner(Strings.SignInRequiredForDownload, true);
            return;
        }
        _isQueueRunning = true;
        _queueSummary = null;
        _jobPhases.Clear();
        ClearBanner();
        _queueRowIds = new List<string> { row.Id };
        _progressTotal = 1;
        _progressIndex = 1;
        _progressName = row.Name;
        _progressStage = "";
        _queueCts = new CancellationTokenSource();
        UpdateHeader();
        UpdateQueueUi();
        var coordinator = new InstallCoordinator(_engine, _deviceService, _store);
        QueueSummary summary;
        try
        {
            summary = await coordinator.RefreshLibraryAsync(new LibraryRefreshRequest(row, accountId),
                update => Dispatcher.BeginInvoke(new Action(() => ApplyUpdate(update))), _queueCts.Token);
        }
        catch (OperationCanceledException)
        {
            summary = new QueueSummary { Cancelled = 1 };
        }
        _isQueueRunning = false;
        _queueCts?.Dispose();
        _queueCts = null;
        try { _library = await _store.LoadAsync(); } catch { }
        RebuildRows();
        if (summary.Installed > 0)
        {
            var version = row.BundleId != null && _library.TryGetValue(row.BundleId, out var entry) ? entry.Version : "";
            ShowBanner(Strings.LibraryRefreshed(row.Name, version), false);
        }
        else if (summary.Cancelled > 0)
        {
            ShowBanner(Strings.LibraryRefreshedCancelled, false);
        }
        else if (_jobPhases.TryGetValue(row.Id, out var phase) && phase is FailedPhase failed)
        {
            ShowBanner(failed.Message, true);
        }
        UpdateHeader();
        UpdateQueueUi();
    }

    // MARK: - Library import

    private async void AddIpaButton_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFileDialog
        {
            Title = Strings.AddIpa,
            Filter = "IPA files (*.ipa)|*.ipa",
            Multiselect = true,
        };
        if (dialog.ShowDialog(this) != true) return;
        await ImportExternalIpasAsync(dialog.FileNames);
    }

    private async Task ImportExternalIpasAsync(IEnumerable<string> paths)
    {
        var imported = 0;
        var failed = 0;
        foreach (var path in paths.Where(p => p.EndsWith(".ipa", StringComparison.OrdinalIgnoreCase)))
        {
            try
            {
                var metadata = await Task.Run(() => IpaMetadataReader.Read(path));
                await _store.ImportIpaAsync(path, metadata, metadata.AppId, null, null,
                    Array.Empty<string>(), null, null, "external");
                imported++;
            }
            catch
            {
                failed++;
            }
        }
        try { _library = await _store.LoadAsync(); } catch { }
        RebuildRows();
        if (failed == 0 && imported > 0) ShowBanner(Strings.ImportedDropped(imported), false);
        else if (imported > 0) ShowBanner(Strings.ImportedDroppedPartial(imported, failed), true);
        else if (failed > 0) ShowBanner(Strings.ImportedDroppedFailed(failed), true);
    }

    private async void ImportImazingButton_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFolderDialog { Title = "Выберите папку Library из iMazing" };
        if (dialog.ShowDialog(this) != true) return;
        var result = await ImazingImporter.ImportFolderAsync(dialog.FolderName, _store);
        try { _library = await _store.LoadAsync(); } catch { }
        RebuildRows();
        if (result.Failed == 0 && result.Imported > 0)
            ShowBanner(Strings.ImportedFromImazing(result.Imported), false);
        else if (result.Imported > 0)
        {
            ShowBanner(Strings.ImportedPartial(result.Imported, result.Failed), true);
            RecordError(Strings.ImportedPartial(result.Imported, result.Failed));
        }
        else if (result.Failed > 0)
        {
            ShowBanner(Strings.ImportFailed(result.Failed), true);
            RecordError(Strings.ImportFailed(result.Failed));
        }
        else
        {
            ShowBanner("В выбранной папке не найдено приложений iMazing (Apps с IPA).", true);
        }
    }

    private void Window_DragEnter(object sender, DragEventArgs e)
    {
        if (HasIpaDrop(e)) DropOverlay.Visibility = Visibility.Visible;
    }

    private void Window_DragLeave(object sender, DragEventArgs e)
    {
        DropOverlay.Visibility = Visibility.Collapsed;
    }

    private void Window_DragOver(object sender, DragEventArgs e)
    {
        if (HasIpaDrop(e))
        {
            e.Effects = DragDropEffects.Copy;
            e.Handled = true;
        }
    }

    private async void Window_Drop(object sender, DragEventArgs e)
    {
        DropOverlay.Visibility = Visibility.Collapsed;
        if (!HasIpaDrop(e)) return;
        var files = (string[])e.Data.GetData(DataFormats.FileDrop)!;
        await ImportExternalIpasAsync(files);
    }

    private static bool HasIpaDrop(DragEventArgs e)
    {
        if (!e.Data.GetDataPresent(DataFormats.FileDrop)) return false;
        var files = e.Data.GetData(DataFormats.FileDrop) as string[];
        return files != null && files.Any(f => f.EndsWith(".ipa", StringComparison.OrdinalIgnoreCase));
    }

    // MARK: - Recovery tab (offloaded apps)

    private void MainTabs_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!_uiInitialized) return;
        var index = MainTabs.SelectedIndex;
        if (index < 0 || index == _activeTabIndex) return;
        _activeTabIndex = index;
        FilterBar.Visibility = _activeTabIndex == 0 ? Visibility.Visible : Visibility.Collapsed;
        UpdateQueueUi();
        if (_activeTabIndex == 1) _ = RefreshOffloadedAsync();
    }

    private async void RecoveryRefreshButton_Click(object sender, RoutedEventArgs e)
    {
        _storeLookupAttempted.Clear();
        await RefreshOffloadedAsync();
    }

    private async Task RefreshOffloadedAsync()
    {
        if (_offloadedLoading)
        {
            _offloadedRefreshQueued = true;
            return;
        }
        var device = _device;
        if (device == null)
        {
            _offloadedApps.Clear();
            _recoveryCandidates.Clear();
            _recoveryItems.Clear();
            _offloadedError = null;
            UpdateRecoveryUi();
            return;
        }
        _offloadedLoading = true;
        RecoveryRefreshButton.IsEnabled = false;
        try
        {
            var toolsDir = Path.Combine(_helpersDir, "tools");
            var apps = await Task.Run(() => WindowsOffloadedReader.Read(toolsDir, device.Udid, device.Transport));
            if (_device?.Udid != device.Udid) return;
            _offloadedApps.Clear();
            _offloadedApps.AddRange(apps);
            _offloadedError = null;
            await RebuildRecoveryCandidatesAsync();
        }
        catch (Exception ex)
        {
            if (_device?.Udid != device.Udid) return;
            _offloadedApps.Clear();
            _recoveryCandidates.Clear();
            _recoveryItems.Clear();
            var message = ex.Message;
            if (message.Contains("installation_proxy") || message.Contains("открыть устройство"))
                message += " Разблокируйте устройство и подключите кабелем или по Wi-Fi, затем нажмите «Обновить».";
            _offloadedError = message;
            RecordError(message);
        }
        finally
        {
            _offloadedLoading = false;
            UpdateRecoveryUi();
            if (_offloadedRefreshQueued)
            {
                _offloadedRefreshQueued = false;
                _ = RefreshOffloadedAsync();
            }
        }
    }

    private string StoreCountry
    {
        get
        {
            try
            {
                var region = RegionInfo.CurrentRegion.TwoLetterISORegionName;
                if (!string.IsNullOrEmpty(region) && region.Length == 2) return region.ToLowerInvariant();
            }
            catch { }
            return "us";
        }
    }

    private async Task RebuildRecoveryCandidatesAsync()
    {
        var accounts = SignedInAccounts
            .Select(a => new AccountPurchases(a.Id, a.Email,
                _purchasesByAccount.TryGetValue(a.Id, out var list) ? list : new List<PurchaseItem>()))
            .ToList();
        var pending = new List<string>();
        foreach (var app in _offloadedApps)
        {
            if (!RecoveryPlanner.NeedsStoreLookup(app, accounts, _library)) continue;
            if (_storeLookupAttempted.Contains(app.BundleId) || _storeAvailability.ContainsKey(app.BundleId)) continue;
            if (!pending.Contains(app.BundleId, StringComparer.OrdinalIgnoreCase)) pending.Add(app.BundleId);
        }
        if (pending.Count > 0)
        {
            var country = StoreCountry;
            var gate = new SemaphoreSlim(4, 4);
            var tasks = pending.Select(async bundleId =>
            {
                await gate.WaitAsync();
                try
                {
                    var available = await StoreAvailability.CheckAsync(bundleId, country, _storeHttp);
                    return (bundleId, available);
                }
                finally
                {
                    gate.Release();
                }
            }).ToList();
            var results = await Task.WhenAll(tasks);
            foreach (var (bundleId, available) in results)
            {
                _storeLookupAttempted.Add(bundleId);
                if (available is bool value) _storeAvailability[bundleId] = value;
            }
        }
        var availability = new Dictionary<string, bool?>(StringComparer.OrdinalIgnoreCase);
        foreach (var pair in _storeAvailability) availability[pair.Key] = pair.Value;
        _recoveryCandidates = RecoveryPlanner.SelectRemoved(_offloadedApps, accounts, _library, availability);
        _selectedRecoveryIds.IntersectWith(_recoveryCandidates.Select(c => c.App.BundleId));
        _recoveryItems.Clear();
        foreach (var candidate in _recoveryCandidates)
        {
            var item = new RecoveryItem(candidate, OnRecoverySelectionChanged);
            if (_selectedRecoveryIds.Contains(candidate.App.BundleId)) item.IsSelected = true;
            _recoveryItems.Add(item);
            _ = LoadRecoveryIconAsync(item);
        }
        UpdateRecoveryUi();
    }

    private async Task LoadRecoveryIconAsync(RecoveryItem item)
    {
        var bundleId = item.App.BundleId;
        if (string.IsNullOrEmpty(bundleId)) return;
        try
        {
            var cached = Path.Combine(_store.IconsDirectory, $"{bundleId}.png");
            string? path = File.Exists(cached) ? cached : null;
            if (path == null)
            {
                await IconFetchGate.WaitAsync();
                try { path = await IconLoader.FetchAsync(bundleId, _store.IconsDirectory); }
                finally { IconFetchGate.Release(); }
            }
            if (path == null || !File.Exists(path)) return;
            var bitmap = LoadBitmap(path);
            if (bitmap != null) item.Icon = bitmap;
        }
        catch
        {
            // иконка необязательна
        }
    }

    private void UpdateRecoveryUi()
    {
        if (!_uiInitialized) return;
        RecoveryTab.Header = _recoveryCandidates.Count > 0
            ? $"{Strings.RecoveryTabTitle} ({_recoveryCandidates.Count})"
            : Strings.RecoveryTabTitle;
        RecoveryHintText.Text = _offloadedError ?? Strings.RecoverySubtitle;
        RecoveryRefreshButton.IsEnabled = _device != null && !_isQueueRunning && !_offloadedLoading;
        var hasItems = _recoveryItems.Count > 0;
        UpdateRecoverySelectionUi();
        RecoveryList.Visibility = hasItems ? Visibility.Visible : Visibility.Collapsed;
        RecoveryEmptyPanel.Visibility = hasItems ? Visibility.Collapsed : Visibility.Visible;
        if (!hasItems)
        {
            if (_device == null)
            {
                RecoveryEmptyTitle.Text = Strings.RecoveryNoDevice;
                RecoveryEmptySubtitle.Text = Strings.NoDeviceHint;
            }
            else if (_offloadedError != null)
            {
                RecoveryEmptyTitle.Text = "Не удалось получить список снятых приложений";
                RecoveryEmptySubtitle.Text = _offloadedError;
            }
            else
            {
                RecoveryEmptyTitle.Text = Strings.RecoveryEmpty;
                RecoveryEmptySubtitle.Text = Strings.RecoveryEmptyHint;
            }
        }
    }

    private void OnRecoverySelectionChanged(RecoveryItem item, bool selected)
    {
        if (selected) _selectedRecoveryIds.Add(item.App.BundleId);
        else _selectedRecoveryIds.Remove(item.App.BundleId);
        UpdateRecoverySelectionUi();
    }

    private int SelectedRecoverableCount =>
        _recoveryCandidates.Count(c => _selectedRecoveryIds.Contains(c.App.BundleId) && c.Source != RecoverySource.None);

    private void UpdateRecoverySelectionUi()
    {
        if (!_uiInitialized) return;
        var count = SelectedRecoverableCount;
        RecoveryInstallButton.Content = Strings.RecoveryInstallSelected(count);
        RecoveryInstallButton.IsEnabled = count > 0 && !_isQueueRunning && _device != null;
        RecoveryInstallButton.Visibility = _recoveryCandidates.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        RecoverySelectAllButton.IsEnabled = _recoveryCandidates.Count > 0 && !_isQueueRunning;
        RecoveryClearButton.IsEnabled = _selectedRecoveryIds.Count > 0 && !_isQueueRunning;
    }

    private void RecoverySelectAllButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning) return;
        foreach (var item in _recoveryItems.Where(i => i.CanRecover))
            item.IsSelected = true;
    }

    private void RecoveryClearButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning) return;
        foreach (var item in _recoveryItems) item.IsSelected = false;
        _selectedRecoveryIds.Clear();
        UpdateRecoverySelectionUi();
    }

    private async void RecoveryInstallButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isQueueRunning || _device == null) return;
        var rows = new List<AppRow>();
        foreach (var candidate in _recoveryCandidates)
        {
            if (candidate.Source == RecoverySource.None) continue;
            if (!_selectedRecoveryIds.Contains(candidate.App.BundleId)) continue;
            var row = BuildRecoveryRow(candidate);
            if (row != null) rows.Add(row);
        }
        if (rows.Count == 0) return;
        await StartQueueAsync(rows);
    }

    private AppRow? BuildRecoveryRow(RecoveryCandidate candidate)
    {
        if (candidate.Source == RecoverySource.Library && candidate.LibraryEntry != null)
        {
            var entry = candidate.LibraryEntry;
            return new AppRow
            {
                Id = $"recover:{entry.BundleId}",
                AppId = entry.AppId ?? candidate.Purchase?.AppId,
                BundleId = entry.BundleId,
                Name = string.IsNullOrWhiteSpace(candidate.App.Name) ? entry.Name : candidate.App.Name,
                TargetVersion = entry.Version,
                State = RowState.InLibrary(entry.Version),
                Library = entry,
                AccountId = candidate.AccountId ?? _status?.ActiveAccount?.Id,
                AccountEmail = candidate.AccountEmail,
            };
        }
        if (candidate.Source == RecoverySource.Purchase && candidate.Purchase != null)
        {
            var purchase = candidate.Purchase;
            var accountId = candidate.AccountId ?? _status?.ActiveAccount?.Id ?? "";
            if (string.IsNullOrEmpty(accountId))
            {
                ShowBanner(Strings.SignInRequiredForDownload, true);
                return null;
            }
            return new AppRow
            {
                Id = $"app:{accountId}:{purchase.AppId}",
                AppId = purchase.AppId,
                BundleId = string.IsNullOrEmpty(purchase.BundleId) ? candidate.App.BundleId : purchase.BundleId,
                Name = candidate.App.Name,
                TargetVersion = null,
                State = RowState.NotDownloaded(null),
                Purchase = purchase,
                AccountId = accountId,
                AccountEmail = candidate.AccountEmail,
                IsHiddenPurchase = true,
                IsInActivePurchases = true,
            };
        }
        return null;
    }

    private async void RecoveryActionButton_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.DataContext is not RecoveryItem item) return;
        if (_isQueueRunning) return;
        if (item.Candidate.Source == RecoverySource.None)
        {
            await PickIpaForRecoveryAsync(item.Candidate);
            return;
        }
        if (_device == null) return;
        var row = BuildRecoveryRow(item.Candidate);
        if (row == null) return;
        await StartQueueAsync(new[] { row });
    }

    private async Task PickIpaForRecoveryAsync(RecoveryCandidate candidate)
    {
        var dialog = new OpenFileDialog
        {
            Title = $"{Strings.RecoveryPickIpaTitle} для «{candidate.App.Name}»",
            Filter = "IPA files (*.ipa)|*.ipa",
            Multiselect = false,
        };
        if (dialog.ShowDialog(this) != true) return;
        var path = dialog.FileName;
        IpaMetadata meta;
        try
        {
            meta = await Task.Run(() => IpaMetadataReader.Read(path));
        }
        catch (Exception ex)
        {
            ShowBanner($"Не удалось прочитать IPA: {ex.Message}", true);
            RecordError(ex.Message);
            return;
        }
        if (!string.Equals(meta.BundleId, candidate.App.BundleId, StringComparison.OrdinalIgnoreCase))
        {
            var message = $"Выбранный IPA относится к другому приложению ({meta.BundleId}), а для «{candidate.App.Name}» нужен {candidate.App.BundleId}.";
            ShowBanner(message, true);
            RecordError(message);
            return;
        }
        try
        {
            await _store.ImportIpaAsync(path, meta, meta.AppId ?? candidate.Purchase?.AppId,
                candidate.AccountId, null, Array.Empty<string>(), null, null, "external");
            _library = await _store.LoadAsync();
            RebuildRows();
            await RebuildRecoveryCandidatesAsync();
            UpdateRecoveryUi();
            var updated = _recoveryCandidates.FirstOrDefault(c =>
                string.Equals(c.App.BundleId, candidate.App.BundleId, StringComparison.OrdinalIgnoreCase));
            var row = updated != null ? BuildRecoveryRow(updated) : null;
            if (row != null && _device != null && !_isQueueRunning)
            {
                await StartQueueAsync(new[] { row });
            }
            else
            {
                ShowBanner($"IPA «{candidate.App.Name}» добавлен в библиотеку.", false);
            }
        }
        catch (Exception ex)
        {
            ShowBanner($"Не удалось добавить IPA в библиотеку: {ex.Message}", true);
            RecordError(ex.Message);
        }
    }

    // MARK: - Updates and diagnostics

    private async Task CheckForUpdatesAsync(bool silent)
    {
        var info = await _updateService.CheckAsync(CurrentVersion);
        if (info != null)
        {
            _updateInfo = info;
            _isUpdating = false;
            UpdateInstallButton.IsEnabled = true;
            UpdateReleaseButton.IsEnabled = true;
            UpdateInstallButton.Content = Strings.UpdateNow;
            UpdateText.Text = Strings.UpdateAvailable(info.Version);
            UpdateBorder.Visibility = Visibility.Visible;
        }
        else if (!silent)
        {
            ShowBanner(Strings.UpdateUpToDate(CurrentVersion), false);
        }
    }

    private async void UpdateInstallButton_Click(object sender, RoutedEventArgs e)
    {
        if (_updateInfo == null || _isUpdating) return;
        if (_isQueueRunning)
        {
            ShowBanner(Strings.UpdateBusyWithQueue, true);
            return;
        }
        var info = _updateInfo;
        _isUpdating = true;
        UpdateInstallButton.IsEnabled = false;
        UpdateReleaseButton.IsEnabled = false;
        UpdateText.Text = Strings.UpdateDownloading(0);
        try
        {
            var progress = new Progress<double>(value =>
            {
                if (!_isUpdating) return;
                var percent = (int)Math.Round(Math.Clamp(value, 0, 1) * 100);
                UpdateText.Text = Strings.UpdateDownloading(percent);
            });
            var installerPath = await _updateService.DownloadInstallerAsync(
                info, Path.Combine(_dataRoot, "Updates"), progress);
            UpdateText.Text = Strings.UpdateInstalling;
            LaunchInstallerAndExit(installerPath);
        }
        catch (Exception ex)
        {
            _isUpdating = false;
            UpdateInstallButton.IsEnabled = true;
            UpdateReleaseButton.IsEnabled = true;
            UpdateText.Text = Strings.UpdateAvailable(info.Version);
            var message = ex is UpdateException ? ex.Message : $"Не удалось обновить: {ex.Message}";
            ShowBanner(message, true);
            RecordError(message);
        }
    }

    private void LaunchInstallerAndExit(string installerPath)
    {
        try
        {
            const string setupArgs = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /FORCECLOSEAPPLICATIONS /AUTOUPDATE=1";
            var cmdArgs = $"/c ping -n 2 127.0.0.1 >nul & start \"\" \"{installerPath}\" {setupArgs}";
            Process.Start(new ProcessStartInfo("cmd.exe", cmdArgs)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = Path.GetDirectoryName(installerPath) ?? _dataRoot,
            });
        }
        catch (Exception ex)
        {
            _isUpdating = false;
            UpdateInstallButton.IsEnabled = true;
            UpdateReleaseButton.IsEnabled = true;
            ShowBanner($"Не удалось запустить установщик обновления: {ex.Message}", true);
            RecordError(ex.Message);
            return;
        }
        Close();
    }

    private void UpdateReleaseButton_Click(object sender, RoutedEventArgs e)
    {
        if (_updateInfo == null) return;
        try
        {
            Process.Start(new ProcessStartInfo(_updateInfo.ReleaseUrl) { UseShellExecute = true });
        }
        catch (Exception ex)
        {
            RecordError(ex.Message);
        }
    }

    private void UpdateCloseButton_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdating) return;
        UpdateBorder.Visibility = Visibility.Collapsed;
    }

    private void AboutButton_Click(object sender, RoutedEventArgs e)
    {
        var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var unicornRoot = Path.Combine(localAppData, "ipatool", "unicorn");
        var diagnostics = Diagnostics.Text(
            CurrentVersion,
            _status?.Version,
            _helpersDir,
            Path.Combine(_helpersDir, "tools"),
            _device,
            _device == null ? null : _installedVersions.Count,
            SignedInAccounts.Count,
            _lastErrors,
            DeviceService.ProbeNetmuxd(),
            Diagnostics.UnicornCacheSummary(unicornRoot));
        var window = new AboutWindow(CurrentVersion, diagnostics) { Owner = this };
        window.ShowDialog();
    }
}
