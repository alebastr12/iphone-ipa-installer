using System.Text.Json.Serialization;

namespace IPAInstaller.Core;

public sealed class EngineAccount
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("email")] public string Email { get; set; } = "";
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("storefront")] public string? Storefront { get; set; }
    [JsonPropertyName("dsid")] public string? Dsid { get; set; }
    [JsonPropertyName("authenticated")] public bool Authenticated { get; set; }
    [JsonPropertyName("active")] public bool? Active { get; set; }
}

public sealed class EngineStatus
{
    [JsonPropertyName("authenticated")] public bool Authenticated { get; set; }
    [JsonPropertyName("account")] public EngineAccount? Account { get; set; }
    [JsonPropertyName("accounts")] public List<EngineAccount> Accounts { get; set; } = new();
    [JsonPropertyName("activeAccountId")] public string? ActiveAccountId { get; set; }
    [JsonPropertyName("version")] public string? Version { get; set; }

    [JsonIgnore]
    public EngineAccount? ActiveAccount
    {
        get
        {
            if (Account != null) return Account;
            if (!string.IsNullOrEmpty(ActiveAccountId))
            {
                var match = Accounts.FirstOrDefault(a => a.Id == ActiveAccountId);
                if (match != null) return match;
            }
            return Accounts.FirstOrDefault(a => a.Authenticated);
        }
    }

    [JsonIgnore]
    public List<EngineAccount> SignedInAccounts
    {
        get
        {
            var authenticated = Accounts.Where(a => a.Authenticated).ToList();
            if (authenticated.Count > 0) return authenticated;
            if (Account?.Authenticated == true) return new List<EngineAccount> { Account };
            if (Authenticated && ActiveAccount != null) return new List<EngineAccount> { ActiveAccount };
            return new List<EngineAccount>();
        }
    }
}

public sealed class PurchaseItem
{
    [JsonPropertyName("appId")] public long AppId { get; set; }
    [JsonPropertyName("bundleId")] public string? BundleId { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("version")] public string? Version { get; set; }
    [JsonPropertyName("purchaseDate")] public string? PurchaseDate { get; set; }
    [JsonPropertyName("platforms")] public List<string>? Platforms { get; set; }
    [JsonPropertyName("hiddenFromStorefront")] public bool? HiddenFromStorefront { get; set; }
}

public sealed class LoginResponse
{
    [JsonPropertyName("success")] public bool Success { get; set; }
    [JsonPropertyName("authCodeRequired")] public bool? AuthCodeRequired { get; set; }
    [JsonPropertyName("loginAttemptId")] public string? LoginAttemptId { get; set; }
    [JsonPropertyName("message")] public string? Message { get; set; }
}

public sealed class PurchasesResponse
{
    [JsonPropertyName("success")] public bool Success { get; set; }
    [JsonPropertyName("count")] public int? Count { get; set; }
    [JsonPropertyName("cached")] public bool? Cached { get; set; }
    [JsonPropertyName("fetchedAt")] public double? FetchedAt { get; set; }
    [JsonPropertyName("items")] public List<PurchaseItem> Items { get; set; } = new();
}

public sealed class DownloadJobDto
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("appName")] public string? AppName { get; set; }
    [JsonPropertyName("bundleId")] public string? BundleId { get; set; }
    [JsonPropertyName("appId")] public long? AppId { get; set; }
    [JsonPropertyName("version")] public string? Version { get; set; }
    [JsonPropertyName("progress")] public double? Progress { get; set; }
    [JsonPropertyName("bytesRead")] public long? BytesRead { get; set; }
    [JsonPropertyName("totalBytes")] public long? TotalBytes { get; set; }
    [JsonPropertyName("speed")] public string? Speed { get; set; }
    [JsonPropertyName("status")] public string Status { get; set; } = "";
    [JsonPropertyName("error")] public string? Error { get; set; }
    [JsonPropertyName("warning")] public string? Warning { get; set; }
    [JsonPropertyName("outputPath")] public string? OutputPath { get; set; }
}

public enum DeviceTransport
{
    Usb,
    Network,
}

public sealed class DeviceInfo
{
    [JsonPropertyName("udid")] public string Udid { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("productVersion")] public string? ProductVersion { get; set; }
    [JsonPropertyName("productType")] public string? ProductType { get; set; }
    [JsonPropertyName("paired")] public bool? Paired { get; set; }
    [JsonPropertyName("usb")] public bool? Usb { get; set; }
    [JsonPropertyName("wireless")] public bool? Wireless { get; set; }
    [JsonPropertyName("network")] public bool? Network { get; set; }
    [JsonPropertyName("batteryPercent")] public int? BatteryPercent { get; set; }
    [JsonPropertyName("onPower")] public bool? OnPower { get; set; }

    [JsonIgnore]
    public string Id => Udid;

    /// USB предпочтительнее, если устройство видно и по кабелю; иначе — сеть (Wi-Fi).
    [JsonIgnore]
    public DeviceTransport Transport
    {
        get
        {
            if (Usb == true) return DeviceTransport.Usb;
            if (Network == true || Wireless == true) return DeviceTransport.Network;
            return DeviceTransport.Usb;
        }
    }
}

public sealed class InstalledApp
{
    public string BundleId { get; init; } = "";
    public string Version { get; init; } = "";
    public string? DisplayName { get; init; }
}

public sealed class LibraryEntry
{
    public string BundleId { get; set; } = "";
    public long? AppId { get; set; }
    public string Name { get; set; } = "";
    public string Version { get; set; } = "";
    public string Build { get; set; } = "";
    public string Executable { get; set; } = "";
    public string? MinimumOS { get; set; }
    public string FileName { get; set; } = "";
    public long Size { get; set; }
    public double Mtime { get; set; }
    public string? IconFile { get; set; }
    public string? AccountId { get; set; }
    public string? Dsid { get; set; }
    public List<string> SinfFiles { get; set; } = new();
    public string? MetadataFile { get; set; }
    public bool HasEmbeddedSinf { get; set; }
    public string Source { get; set; } = "scan";
    public double AddedAt { get; set; }
}

public enum RowStateKind
{
    Installed,
    UpdateAvailable,
    NewerOnDevice,
    InLibrary,
    NotDownloaded,
}

public sealed record RowState(RowStateKind Kind, string? InstalledVersion, string? TargetVersion, string? LibraryVersion)
{
    public static RowState Installed(string installed, string? target) =>
        new(RowStateKind.Installed, installed, target, null);
    public static RowState UpdateAvailable(string installed, string target) =>
        new(RowStateKind.UpdateAvailable, installed, target, null);
    public static RowState NewerOnDevice(string installed, string target) =>
        new(RowStateKind.NewerOnDevice, installed, target, null);
    public static RowState InLibrary(string version) =>
        new(RowStateKind.InLibrary, null, version, version);
    public static RowState NotDownloaded(string? target) =>
        new(RowStateKind.NotDownloaded, null, target, null);
}

public sealed class AppRow
{
    public string Id { get; init; } = "";
    public long? AppId { get; init; }
    public string? BundleId { get; init; }
    public string Name { get; init; } = "";
    public string? TargetVersion { get; init; }
    public string? InstalledVersion { get; init; }
    public RowState State { get; init; } = RowState.NotDownloaded(null);
    public bool IsInActivePurchases { get; init; }
    public bool IsHiddenPurchase { get; init; }
    public PurchaseItem? Purchase { get; init; }
    public LibraryEntry? Library { get; init; }
    public string? AccountId { get; init; }
    public string? AccountEmail { get; init; }

    /// Приложение удалено из App Store (скрыто из витрины) либо есть только в локальной
    /// библиотеке и отсутствует в покупках активного Apple ID.
    [JsonIgnore]
    public bool IsRemovedFromStore => Purchase != null ? Purchase.HiddenFromStorefront == true : !IsInActivePurchases;

    /// В библиотеке лежит IPA старее, чем последняя версия в App Store (по списку покупок).
    [JsonIgnore]
    public bool LibraryIsOutdated
    {
        get
        {
            if (Purchase == null || Library == null) return false;
            var latest = Purchase.Version?.Trim() ?? "";
            if (latest.Length == 0) return false;
            return VersionComparer.Compare(Library.Version, latest) < 0;
        }
    }
}

public abstract record JobPhase;
public sealed record QueuedPhase : JobPhase;
public sealed record DownloadingPhase(long BytesRead, long TotalBytes, string? Speed) : JobPhase;
public sealed record InstallingPhase(double Progress, string? Stage) : JobPhase;
public sealed record DonePhase : JobPhase;
public sealed record SkippedPhase(string Reason) : JobPhase;
public sealed record FailedPhase(string Message, string Log) : JobPhase;
public sealed record CancelledPhase : JobPhase;

public sealed record JobUpdate(string RowId, JobPhase Phase);

public sealed class QueueSummary
{
    public int Installed { get; set; }
    public int Skipped { get; set; }
    public int Failed { get; set; }
    public int Cancelled { get; set; }

    public QueueSummary() { }

    public QueueSummary(int installed, int skipped, int failed, int cancelled)
    {
        Installed = installed;
        Skipped = skipped;
        Failed = failed;
        Cancelled = cancelled;
    }
}
