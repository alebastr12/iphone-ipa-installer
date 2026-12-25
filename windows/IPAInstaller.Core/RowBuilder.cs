namespace IPAInstaller.Core;

public sealed record AccountPurchases(string AccountId, string Email, IReadOnlyList<PurchaseItem> Purchases);

public enum StoreScope
{
    Active,
    Hidden,
}

public static class RowFilter
{
    /// Active — то, что сейчас есть в App Store (и локальная библиотека);
    /// Hidden — скрытые из витрины покупки и позиции библиотеки вне покупок.
    public static bool MatchesStore(AppRow row, StoreScope scope) =>
        scope == StoreScope.Active
            ? row.Purchase?.HiddenFromStorefront != true
            : row.IsRemovedFromStore;
}

public static class RowBuilder
{
    public static List<AppRow> Build(IReadOnlyList<AccountPurchases> accounts,
        IReadOnlyDictionary<string, LibraryEntry> library,
        IReadOnlyDictionary<string, string> installed, bool isSignedIn)
    {
        var activeAccounts = isSignedIn ? accounts : Array.Empty<AccountPurchases>();
        var libraryByAppId = new Dictionary<long, LibraryEntry>();
        foreach (var entry in library.Values.OrderBy(e => e.BundleId, StringComparer.Ordinal))
        {
            if (entry.AppId is long appId) libraryByAppId.TryAdd(appId, entry);
        }

        var seenAppIds = new HashSet<long>();
        var matchedLibraryIds = new HashSet<string>(StringComparer.Ordinal);
        var rows = new List<AppRow>();

        foreach (var account in activeAccounts)
        {
            foreach (var purchase in account.Purchases)
            {
                if (!IsIPhoneCompatible(purchase) || !IsApplicationPurchase(purchase)) continue;
                if (!seenAppIds.Add(purchase.AppId)) continue;

                var purchaseBundleId = Normalized(purchase.BundleId);
                var purchaseVersion = Normalized(purchase.Version);
                LibraryEntry? entry = null;
                if (libraryByAppId.TryGetValue(purchase.AppId, out var byAppId))
                    entry = byAppId;
                else if (purchaseBundleId != null && library.TryGetValue(purchaseBundleId, out var byBundle))
                    entry = byBundle;
                if (entry != null) matchedLibraryIds.Add(entry.BundleId);

                var bundleId = purchaseBundleId ?? entry?.BundleId;
                var target = entry?.Version ?? purchaseVersion;
                string? installedVersion = null;
                if (bundleId != null) installed.TryGetValue(bundleId, out installedVersion);
                var state = MakeState(installedVersion, target, entry);

                rows.Add(new AppRow
                {
                    Id = $"app:{account.AccountId}:{purchase.AppId}",
                    AppId = purchase.AppId,
                    BundleId = bundleId,
                    Name = purchase.Name,
                    TargetVersion = target,
                    InstalledVersion = installedVersion,
                    State = state,
                    IsInActivePurchases = true,
                    IsHiddenPurchase = purchase.HiddenFromStorefront == true,
                    Purchase = purchase,
                    Library = entry,
                    AccountId = account.AccountId,
                    AccountEmail = account.Email,
                });
            }
        }

        foreach (var entry in library.Values.OrderBy(e => e.BundleId, StringComparer.Ordinal))
        {
            if (matchedLibraryIds.Contains(entry.BundleId)) continue;
            installed.TryGetValue(entry.BundleId, out var installedVersion);
            var state = MakeState(installedVersion, entry.Version, entry);
            rows.Add(new AppRow
            {
                Id = $"lib:{entry.BundleId}",
                AppId = entry.AppId,
                BundleId = entry.BundleId,
                Name = entry.Name,
                TargetVersion = entry.Version,
                InstalledVersion = installedVersion,
                State = state,
                IsInActivePurchases = false,
                IsHiddenPurchase = false,
                Purchase = null,
                Library = entry,
            });
        }

        return rows
            .OrderBy(r => r.Name, StringComparer.OrdinalIgnoreCase)
            .ThenBy(r => r.Id, StringComparer.Ordinal)
            .ToList();
    }

    public static List<AppRow> Build(IReadOnlyList<PurchaseItem> purchases,
        IReadOnlyDictionary<string, LibraryEntry> library,
        IReadOnlyDictionary<string, string> installed, bool isSignedIn)
    {
        var accounts = new[] { new AccountPurchases("", "", isSignedIn ? purchases : Array.Empty<PurchaseItem>()) };
        var activePurchases = isSignedIn ? purchases : Array.Empty<PurchaseItem>();
        var libraryByAppId = new Dictionary<long, LibraryEntry>();
        foreach (var entry in library.Values.OrderBy(e => e.BundleId, StringComparer.Ordinal))
        {
            if (entry.AppId is long appId) libraryByAppId.TryAdd(appId, entry);
        }
        var usedLibraryIds = new HashSet<string>(StringComparer.Ordinal);
        var rows = new List<AppRow>();

        foreach (var purchase in activePurchases)
        {
            if (!IsIPhoneCompatible(purchase) || !IsApplicationPurchase(purchase)) continue;
            var purchaseBundleId = Normalized(purchase.BundleId);
            var purchaseVersion = Normalized(purchase.Version);
            LibraryEntry? entry = null;
            if (libraryByAppId.TryGetValue(purchase.AppId, out var byAppId) && !usedLibraryIds.Contains(byAppId.BundleId))
                entry = byAppId;
            else if (purchaseBundleId != null && library.TryGetValue(purchaseBundleId, out var byBundle) && !usedLibraryIds.Contains(byBundle.BundleId))
                entry = byBundle;
            if (entry != null) usedLibraryIds.Add(entry.BundleId);

            var bundleId = purchaseBundleId ?? entry?.BundleId;
            var target = entry?.Version ?? purchaseVersion;
            string? installedVersion = null;
            if (bundleId != null) installed.TryGetValue(bundleId, out installedVersion);
            var state = MakeState(installedVersion, target, entry);
            rows.Add(new AppRow
            {
                Id = $"app:{purchase.AppId}",
                AppId = purchase.AppId,
                BundleId = bundleId,
                Name = purchase.Name,
                TargetVersion = target,
                InstalledVersion = installedVersion,
                State = state,
                IsInActivePurchases = true,
                IsHiddenPurchase = purchase.HiddenFromStorefront == true,
                Purchase = purchase,
                Library = entry,
            });
        }

        foreach (var entry in library.Values.OrderBy(e => e.BundleId, StringComparer.Ordinal))
        {
            if (usedLibraryIds.Contains(entry.BundleId)) continue;
            installed.TryGetValue(entry.BundleId, out var installedVersion);
            var state = MakeState(installedVersion, entry.Version, entry);
            rows.Add(new AppRow
            {
                Id = $"lib:{entry.BundleId}",
                AppId = entry.AppId,
                BundleId = entry.BundleId,
                Name = entry.Name,
                TargetVersion = entry.Version,
                InstalledVersion = installedVersion,
                State = state,
                IsInActivePurchases = false,
                IsHiddenPurchase = false,
                Purchase = null,
                Library = entry,
            });
        }

        return rows
            .OrderBy(r => r.Name, StringComparer.OrdinalIgnoreCase)
            .ThenBy(r => r.Id, StringComparer.Ordinal)
            .ToList();
    }

    private static RowState MakeState(string? installedVersion, string? targetVersion, LibraryEntry? entry)
    {
        if (installedVersion != null)
        {
            if (targetVersion != null)
            {
                var cmp = VersionComparer.Compare(installedVersion, targetVersion);
                if (cmp < 0) return RowState.UpdateAvailable(installedVersion, targetVersion);
                if (cmp == 0) return RowState.Installed(installedVersion, targetVersion);
                return RowState.NewerOnDevice(installedVersion, targetVersion);
            }
            return RowState.Installed(installedVersion, null);
        }
        if (entry != null) return RowState.InLibrary(entry.Version);
        return RowState.NotDownloaded(targetVersion);
    }

    private static bool IsIPhoneCompatible(PurchaseItem purchase)
    {
        if (purchase.Platforms == null || purchase.Platforms.Count == 0) return true;
        return purchase.Platforms.Any(p =>
            string.Equals(p, "iphone", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(p, "ipad", StringComparison.OrdinalIgnoreCase));
    }

    /// В историю покупок Apple попадают не только приложения, но и пополнения баланса
    /// Apple Account (item-id порядка 8e13). Такие записи не показываются.
    private static bool IsApplicationPurchase(PurchaseItem purchase) =>
        purchase.AppId > 0 && purchase.AppId < 1_000_000_000_000;

    private static string? Normalized(string? value)
    {
        if (value == null) return null;
        var trimmed = value.Trim();
        return trimmed.Length == 0 ? null : trimmed;
    }
}
