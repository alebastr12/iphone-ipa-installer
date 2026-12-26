using System.Text.Json;

namespace IPAInstaller.Core;

public sealed class OffloadedApp
{
    public string BundleId { get; set; } = "";
    public string Name { get; set; } = "";
    public string? Version { get; set; }
    public bool IsPlaceholder { get; set; }
    public bool IsDemotedApp { get; set; }
}

public static class OffloadedAppsParser
{
    /// Разбирает XML plist ответа installation_proxy Lookup (ShowPlaceholders=true).
    /// Оставляет только снятые iOS приложения: IsPlaceholder или IsDemotedApp.
    public static List<OffloadedApp> ParseXml(string xml)
    {
        var root = PlistReader.ParseXml(xml) as Dictionary<string, object?>
                   ?? throw new FormatException("Ответ installation_proxy не является словарём");
        var result = new List<OffloadedApp>();
        foreach (var pair in root)
        {
            if (pair.Value is not Dictionary<string, object?> info) continue;
            var bundleId = NonEmpty(IpaMetadataReader.GetString(info, "CFBundleIdentifier")) ?? NonEmpty(pair.Key);
            if (bundleId == null) continue;
            var isPlaceholder = GetBool(info, "IsPlaceholder");
            var isDemoted = GetBool(info, "IsDemotedApp");
            if (!isPlaceholder && !isDemoted) continue;
            var name = NonEmpty(IpaMetadataReader.GetString(info, "CFBundleDisplayName"))
                       ?? NonEmpty(IpaMetadataReader.GetString(info, "CFBundleName"))
                       ?? bundleId;
            var version = NonEmpty(IpaMetadataReader.GetString(info, "CFBundleShortVersionString"));
            result.Add(new OffloadedApp
            {
                BundleId = bundleId,
                Name = name,
                Version = version,
                IsPlaceholder = isPlaceholder,
                IsDemotedApp = isDemoted,
            });
        }
        return result
            .GroupBy(a => a.BundleId, StringComparer.OrdinalIgnoreCase)
            .Select(g => g.First())
            .OrderBy(a => a.Name, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    private static bool GetBool(Dictionary<string, object?> dict, string key)
    {
        if (!dict.TryGetValue(key, out var value) || value == null) return false;
        return value switch
        {
            bool b => b,
            long l => l != 0,
            int i => i != 0,
            string s => s.Equals("true", StringComparison.OrdinalIgnoreCase) || s == "1",
            _ => false,
        };
    }

    private static string? NonEmpty(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        return value.Trim();
    }
}

public enum RecoverySource
{
    None,
    Library,
    Purchase,
}

public sealed class RecoveryCandidate
{
    public OffloadedApp App { get; init; } = new();
    public bool IsRemovedFromStore { get; init; }
    public RecoverySource Source { get; init; }
    public LibraryEntry? LibraryEntry { get; init; }
    public PurchaseItem? Purchase { get; init; }
    public string? AccountId { get; init; }
    public string? AccountEmail { get; init; }
}

public static class RecoveryPlanner
{
    public static string NormalizeName(string? name)
    {
        if (string.IsNullOrWhiteSpace(name)) return "";
        var text = name.Replace('\u00A0', ' ').Trim().ToLowerInvariant().Replace('ё', 'е');
        var parts = text.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        return string.Join(" ", parts);
    }

    public static int NameMatchScore(string? appName, string? purchaseName)
    {
        var a = NormalizeName(appName);
        var b = NormalizeName(purchaseName);
        if (a.Length == 0 || b.Length == 0) return 0;
        if (a == b) return 1000;
        var ta = Tokenize(a);
        var tb = Tokenize(b);
        if (ta.Count == 0 || tb.Count == 0) return 0;
        if (ta.Count == 1 && tb[0] == ta[0]) return 800;
        if (tb.Count == 1 && ta[0] == tb[0]) return 800;
        if (ta.All(t => t.Length >= 3 && tb.Contains(t)) || tb.All(t => t.Length >= 3 && ta.Contains(t)))
            return 600;
        return 0;
    }

    private static List<string> Tokenize(string normalized)
    {
        var tokens = new List<string>();
        var current = new System.Text.StringBuilder();
        foreach (var ch in normalized)
        {
            if (char.IsLetterOrDigit(ch))
            {
                current.Append(ch);
            }
            else if (current.Length > 0)
            {
                tokens.Add(current.ToString());
                current.Clear();
            }
        }
        if (current.Length > 0) tokens.Add(current.ToString());
        return tokens;
    }

    /// Сопоставляет снятое iOS приложение с покупками и библиотекой.
    /// storeAvailable: true — есть в App Store, false — нет, null — неизвестно/не проверялось.
    public static RecoveryCandidate Classify(OffloadedApp app, IReadOnlyList<AccountPurchases> accounts,
        IReadOnlyDictionary<string, LibraryEntry> library, bool? storeAvailable)
    {
        PurchaseItem? active = null;
        string? activeAccountId = null;
        string? activeAccountEmail = null;
        PurchaseItem? hidden = null;
        string? hiddenAccountId = null;
        string? hiddenAccountEmail = null;
        var hiddenScore = 0;
        var bundleId = app.BundleId;

        foreach (var account in accounts)
        {
            foreach (var purchase in account.Purchases)
            {
                if (purchase.AppId <= 0 || purchase.AppId >= 1_000_000_000_000) continue;
                var sameBundle = !string.IsNullOrEmpty(purchase.BundleId) &&
                                 string.Equals(purchase.BundleId!.Trim(), bundleId, StringComparison.OrdinalIgnoreCase);
                if (purchase.HiddenFromStorefront != true)
                {
                    if (sameBundle && active == null)
                    {
                        active = purchase;
                        activeAccountId = account.AccountId;
                        activeAccountEmail = account.Email;
                    }
                }
                else
                {
                    var score = sameBundle ? 1000 : NameMatchScore(app.Name, purchase.Name);
                    if (score >= 600 && score > hiddenScore)
                    {
                        hidden = purchase;
                        hiddenAccountId = account.AccountId;
                        hiddenAccountEmail = account.Email;
                        hiddenScore = score;
                    }
                }
            }
        }

        LibraryEntry? libraryEntry = null;
        if (!string.IsNullOrEmpty(bundleId))
        {
            library.TryGetValue(bundleId, out libraryEntry);
            if (libraryEntry == null)
                libraryEntry = library.Values.FirstOrDefault(e =>
                    string.Equals(e.BundleId, bundleId, StringComparison.OrdinalIgnoreCase));
        }

        if (active != null)
        {
            return new RecoveryCandidate
            {
                App = app,
                IsRemovedFromStore = false,
                Source = libraryEntry != null ? RecoverySource.Library : RecoverySource.Purchase,
                LibraryEntry = libraryEntry,
                Purchase = active,
                AccountId = activeAccountId,
                AccountEmail = activeAccountEmail,
            };
        }
        if (hidden != null)
        {
            return new RecoveryCandidate
            {
                App = app,
                IsRemovedFromStore = true,
                Source = libraryEntry != null ? RecoverySource.Library : RecoverySource.Purchase,
                LibraryEntry = libraryEntry,
                Purchase = hidden,
                AccountId = hiddenAccountId,
                AccountEmail = hiddenAccountEmail,
            };
        }
        if (libraryEntry != null)
        {
            return new RecoveryCandidate
            {
                App = app,
                IsRemovedFromStore = storeAvailable != true,
                Source = RecoverySource.Library,
                LibraryEntry = libraryEntry,
            };
        }
        return new RecoveryCandidate
        {
            App = app,
            IsRemovedFromStore = storeAvailable == false,
            Source = RecoverySource.None,
        };
    }

    public static List<RecoveryCandidate> SelectRemoved(IReadOnlyList<OffloadedApp> apps,
        IReadOnlyList<AccountPurchases> accounts, IReadOnlyDictionary<string, LibraryEntry> library,
        IReadOnlyDictionary<string, bool?> availability)
    {
        var result = new List<RecoveryCandidate>();
        foreach (var app in apps)
        {
            bool? available = null;
            if (!string.IsNullOrEmpty(app.BundleId) && availability.TryGetValue(app.BundleId, out var value))
                available = value;
            var candidate = Classify(app, accounts, library, available);
            if (candidate.IsRemovedFromStore) result.Add(candidate);
        }
        return result;
    }

    /// Нужно ли проверять наличие приложения в App Store (не нашли в покупках/библиотеке).
    public static bool NeedsStoreLookup(OffloadedApp app, IReadOnlyList<AccountPurchases> accounts,
        IReadOnlyDictionary<string, LibraryEntry> library)
    {
        if (string.IsNullOrEmpty(app.BundleId)) return false;
        var candidate = Classify(app, accounts, library, null);
        return candidate.Source == RecoverySource.None && !candidate.IsRemovedFromStore;
    }
}

public static class StoreAvailability
{
    public static async Task<bool?> CheckAsync(string bundleId, string country, HttpClient? http = null, CancellationToken ct = default)
    {
        if (string.IsNullOrWhiteSpace(bundleId)) return null;
        var client = http ?? SharedHttp;
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(10));
            var url = $"https://itunes.apple.com/lookup?bundleId={Uri.EscapeDataString(bundleId)}&country={Uri.EscapeDataString(country)}&limit=1";
            var json = await client.GetStringAsync(url, cts.Token).ConfigureAwait(false);
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("resultCount", out var count)) return null;
            if (count.ValueKind == JsonValueKind.Number && count.TryGetInt32(out var n))
                return n > 0;
            return null;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch
        {
            return null;
        }
    }

    private static readonly HttpClient SharedHttp = new() { Timeout = Timeout.InfiniteTimeSpan };
}
