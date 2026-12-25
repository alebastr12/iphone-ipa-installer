using IPAInstaller.Core;

namespace IPAInstaller.Core.Tests;

public class RowBuilderTests
{
    [Fact]
    public void BuildsStatesForInstalledNewerUpdateAndLibrary()
    {
        var purchases = new[]
        {
            TestFixtures.Purchase(1, "com.a", "A", "2.0"),
            TestFixtures.Purchase(2, "com.b", "B", "2.0"),
            TestFixtures.Purchase(3, "com.c", "C", "2.0"),
            TestFixtures.Purchase(4, "com.d", "D", "2.0"),
        };
        var library = new Dictionary<string, LibraryEntry>
        {
            ["com.d"] = TestFixtures.Entry("com.d", "1.0", appId: 4),
        };
        var installed = new Dictionary<string, string>
        {
            ["com.a"] = "2.0",
            ["com.b"] = "1.0",
            ["com.c"] = "3.0",
        };
        var rows = RowBuilder.Build(purchases, library, installed, true);
        var byName = rows.ToDictionary(r => r.Name);
        Assert.Equal(RowStateKind.Installed, byName["A"].State.Kind);
        Assert.Equal("2.0", byName["A"].State.InstalledVersion);
        Assert.Equal(RowStateKind.UpdateAvailable, byName["B"].State.Kind);
        Assert.Equal("1.0", byName["B"].State.InstalledVersion);
        Assert.Equal("2.0", byName["B"].State.TargetVersion);
        Assert.Equal(RowStateKind.NewerOnDevice, byName["C"].State.Kind);
        Assert.Equal("3.0", byName["C"].State.InstalledVersion);
        Assert.Equal(RowStateKind.InLibrary, byName["D"].State.Kind);
        Assert.Equal("1.0", byName["D"].Library!.Version);
    }

    [Fact]
    public void HiddenPurchaseAndLibraryOnlyRowAreRemovedFromStore()
    {
        var hidden = TestFixtures.Purchase(10, "com.hidden", "Hidden", "1.0", hidden: true);
        var orphan = TestFixtures.Entry("com.orphan", "1.0", appId: 99, name: "Orphan");
        var rows = RowBuilder.Build(new[] { hidden }, new Dictionary<string, LibraryEntry> { [orphan.BundleId] = orphan },
            new Dictionary<string, string>(), true);
        Assert.True(rows.Single(r => r.Name == "Hidden").IsRemovedFromStore);
        var orphanRow = rows.Single(r => r.Name == "Orphan");
        Assert.True(orphanRow.IsRemovedFromStore);
        Assert.Equal("lib:com.orphan", orphanRow.Id);
        Assert.Null(orphanRow.AccountId);
    }

    [Fact]
    public void LibraryOutdatedDetection()
    {
        var purchase = TestFixtures.Purchase(10, "com.x", "X", "2.0");
        var oldEntry = TestFixtures.Entry("com.x", "1.0", appId: 10, name: "X");
        var freshEntry = TestFixtures.Entry("com.x", "2.0", appId: 10, name: "X");
        var oldRows = RowBuilder.Build(new[] { purchase }, new Dictionary<string, LibraryEntry> { ["com.x"] = oldEntry }, new Dictionary<string, string>(), true);
        Assert.True(oldRows[0].LibraryIsOutdated);
        var freshRows = RowBuilder.Build(new[] { purchase }, new Dictionary<string, LibraryEntry> { ["com.x"] = freshEntry }, new Dictionary<string, string>(), true);
        Assert.False(freshRows[0].LibraryIsOutdated);
        var orphan = TestFixtures.Entry("com.x", "1.0", name: "X");
        var onlyLib = RowBuilder.Build(Array.Empty<PurchaseItem>(), new Dictionary<string, LibraryEntry> { ["com.x"] = orphan }, new Dictionary<string, string>(), false);
        Assert.False(onlyLib[0].LibraryIsOutdated);
    }

    [Fact]
    public void MultiAccountRowsCarryAccountAndDedupe()
    {
        var a = TestFixtures.Purchase(1, "com.a.app", "A");
        var shared = TestFixtures.Purchase(2, "com.s.app", "Shared");
        var b = TestFixtures.Purchase(3, "com.b.app", "B");
        var orphan = TestFixtures.Entry("com.orphan.app", "1.0", appId: 9, name: "Orphan");
        var rows = RowBuilder.Build(new[]
        {
            new AccountPurchases("acc1", "one@example.com", new[] { a, shared }),
            new AccountPurchases("acc2", "two@example.com", new[] { shared, b }),
        }, new Dictionary<string, LibraryEntry> { [orphan.BundleId] = orphan }, new Dictionary<string, string>(), true);
        var byName = rows.ToDictionary(r => r.Name);
        Assert.Equal("app:acc1:1", byName["A"].Id);
        Assert.Equal("acc1", byName["A"].AccountId);
        Assert.Equal("one@example.com", byName["A"].AccountEmail);
        Assert.Equal("acc1", byName["Shared"].AccountId);
        Assert.Equal("acc2", byName["B"].AccountId);
        Assert.Single(rows, r => r.Name == "Shared");
        Assert.Null(byName["Orphan"].AccountId);
        Assert.Equal(4, rows.Count);
    }

    [Fact]
    public void FiltersAddFundsAndNonIosPurchasesAndOrdersByName()
    {
        var addFunds = TestFixtures.Purchase(82084114057631, "com.apple.addfunds", "Add Funds to Apple Account");
        var mac = TestFixtures.Purchase(5, "com.mac", "Mac App", platforms: "mac");
        var ipad = TestFixtures.Purchase(6, "com.ipad", "iPad App", platforms: "ipad");
        var noPlatforms = new PurchaseItem { AppId = 7, BundleId = "com.any", Name = "Any", Version = "1.0" };
        var b = TestFixtures.Purchase(9, "com.z", "zeta");
        var rows = RowBuilder.Build(new[] { addFunds, mac, ipad, noPlatforms, b }, new Dictionary<string, LibraryEntry>(), new Dictionary<string, string>(), true);
        Assert.Equal(new[] { "Any", "iPad App", "zeta" }, rows.Select(r => r.Name).ToArray());
    }

    [Fact]
    public void NotSignedInShowsLibraryOnly()
    {
        var purchase = TestFixtures.Purchase(1, "com.a", "A");
        var entry = TestFixtures.Entry("com.lib", "1.0", name: "Lib");
        var rows = RowBuilder.Build(new[] { purchase }, new Dictionary<string, LibraryEntry> { ["com.lib"] = entry }, new Dictionary<string, string>(), false);
        Assert.Single(rows);
        Assert.Equal("Lib", rows[0].Name);
        Assert.Equal(RowStateKind.InLibrary, rows[0].State.Kind);
    }
}


public class RowFilterTests
{
    [Fact]
    public void ActiveStoreExcludesHiddenPurchasesButKeepsLibraryOnly()
    {
        var hidden = TestFixtures.Purchase(10, "", "Hidden", null, hidden: true);
        var active = TestFixtures.Purchase(11, "com.active", "Active", "1.0", hidden: false);
        var orphan = TestFixtures.Entry("com.orphan", "1.0", appId: 12, name: "Orphan");
        var rows = RowBuilder.Build(new[] { hidden, active },
            new Dictionary<string, LibraryEntry> { [orphan.BundleId] = orphan },
            new Dictionary<string, string>(), true);
        var byName = rows.ToDictionary(r => r.Name);
        Assert.False(RowFilter.MatchesStore(byName["Hidden"], StoreScope.Active));
        Assert.True(RowFilter.MatchesStore(byName["Hidden"], StoreScope.Hidden));
        Assert.True(RowFilter.MatchesStore(byName["Active"], StoreScope.Active));
        Assert.False(RowFilter.MatchesStore(byName["Active"], StoreScope.Hidden));
        Assert.True(RowFilter.MatchesStore(byName["Orphan"], StoreScope.Active));
        Assert.True(RowFilter.MatchesStore(byName["Orphan"], StoreScope.Hidden));
    }

    [Fact]
    public void HiddenStoreNoteExplainsMissingMetadata()
    {
        Assert.Equal("Скрыто из App Store · метаданные недоступны", Strings.HiddenStoreNote(true));
        Assert.Equal("Скрыто из App Store", Strings.HiddenStoreNote(false));
        Assert.Equal("В App Store", Strings.FilterAll);
        Assert.Equal("Скрытые из App Store", Strings.FilterRemoved);
    }
}
