using System.Net;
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


public class OffloadedRecoveryTests
{
    [Fact]
    public void ParserKeepsOnlyOffloadedApps()
    {
        var apps = OffloadedAppsParser.ParseXml(OffloadedFixtures.LookupXml());
        Assert.Equal(2, apps.Count);
        Assert.Contains(apps, a => a.BundleId == "com.offloaded.app" && a.Name == "Offloaded App" && a.IsPlaceholder && a.IsDemotedApp);
        Assert.Contains(apps, a => a.BundleId == "com.offloaded.only" && a.Name == "Only Offloaded" && a.IsPlaceholder && !a.IsDemotedApp);
        Assert.DoesNotContain(apps, a => a.BundleId == "com.installed.app");
    }

    [Fact]
    public void PlannerFindsLibraryPurchaseAndRemovedStatuses()
    {
        var appLib = new OffloadedApp { BundleId = "com.lib", Name = "Lib", IsPlaceholder = true };
        var appHidden = new OffloadedApp { BundleId = "com.hidden", Name = "Скрытое приложение", IsPlaceholder = true };
        var appActive = new OffloadedApp { BundleId = "com.active", Name = "Active", IsPlaceholder = true };
        var appGone = new OffloadedApp { BundleId = "com.gone", Name = "Gone", IsPlaceholder = true };
        var appAvailable = new OffloadedApp { BundleId = "com.avail", Name = "Avail", IsPlaceholder = true };

        var hiddenPurchase = TestFixtures.Purchase(10, "", "Скрытое  приложение", null, hidden: true);
        var activePurchase = TestFixtures.Purchase(11, "com.active", "Active", "1.0", hidden: false);
        var accounts = new[] { new AccountPurchases("acc", "a@example.com", new[] { hiddenPurchase, activePurchase }) };
        var library = new Dictionary<string, LibraryEntry> { ["com.lib"] = TestFixtures.Entry("com.lib", "2.0", name: "Lib") };
        var availability = new Dictionary<string, bool?>
        {
            ["com.gone"] = false,
            ["com.avail"] = true,
        };

        var candidates = RecoveryPlanner.SelectRemoved(new[] { appLib, appHidden, appActive, appGone, appAvailable },
            accounts, library, availability);
        var byId = candidates.ToDictionary(c => c.App.BundleId);
        Assert.Equal(3, candidates.Count);
        Assert.Equal(RecoverySource.Library, byId["com.lib"].Source);
        Assert.Equal("2.0", byId["com.lib"].LibraryEntry?.Version);
        Assert.Equal(RecoverySource.Purchase, byId["com.hidden"].Source);
        Assert.Equal(10, byId["com.hidden"].Purchase?.AppId);
        Assert.Equal("acc", byId["com.hidden"].AccountId);
        Assert.Equal("a@example.com", byId["com.hidden"].AccountEmail);
        Assert.Equal(RecoverySource.None, byId["com.gone"].Source);
        Assert.False(byId.ContainsKey("com.active"));
        Assert.False(byId.ContainsKey("com.avail"));

        Assert.True(RecoveryPlanner.NeedsStoreLookup(appGone, accounts, library));
        Assert.False(RecoveryPlanner.NeedsStoreLookup(appHidden, accounts, library));
        Assert.False(RecoveryPlanner.NeedsStoreLookup(appLib, accounts, library));
        Assert.False(RecoveryPlanner.NeedsStoreLookup(appActive, accounts, library));
    }

    [Fact]
    public void FuzzyHiddenPurchaseNameMatching()
    {
        var cases = new (string App, string Purchase)[]
        {
            ("Лента", "ЛЕНТА・заказать продукты на дом"),
            ("Okko", "Okko: прямой эфир и телеканалы"),
            ("СберМаркет", "СберМаркет: Доставка продуктов"),
            ("Пассажирам", "РЖД Пассажирам: билеты; вокзал"),
            ("БКС", "БКС Мир инвестиций - трейдинг"),
            ("Чайная", "Чайная церемония"),
        };
        foreach (var (app, purchase) in cases)
        {
            Assert.True(RecoveryPlanner.NameMatchScore(app, purchase) >= 600, $"{app} vs {purchase}");
            var offloaded = new OffloadedApp { BundleId = "com.example." + app, Name = app, IsPlaceholder = true };
            var hidden = TestFixtures.Purchase(77, "", purchase, null, hidden: true);
            var candidate = RecoveryPlanner.Classify(offloaded,
                new[] { new AccountPurchases("acc", "a@example.com", new[] { hidden }) },
                new Dictionary<string, LibraryEntry>(), false);
            Assert.True(candidate.IsRemovedFromStore);
            Assert.Equal(RecoverySource.Purchase, candidate.Source);
            Assert.Equal(77, candidate.Purchase?.AppId);
        }
        Assert.Equal(0, RecoveryPlanner.NameMatchScore("CraftT", "Совсем другое"));
        Assert.Equal(1000, RecoveryPlanner.NameMatchScore("Okko", "Okko"));
    }

    [Fact]
    public void LibraryOnlyMatchesStoreAvailableAndUnknown()
    {
        var app = new OffloadedApp { BundleId = "com.lib", Name = "Lib", IsPlaceholder = true };
        var library = new Dictionary<string, LibraryEntry> { ["com.lib"] = TestFixtures.Entry("com.lib", "1.0", name: "Lib") };
        var libCandidate = RecoveryPlanner.Classify(app, Array.Empty<AccountPurchases>(), library, false);
        Assert.True(libCandidate.IsRemovedFromStore);
        Assert.Equal(RecoverySource.Library, libCandidate.Source);
        var available = RecoveryPlanner.Classify(app, Array.Empty<AccountPurchases>(), library, true);
        Assert.False(available.IsRemovedFromStore);
    }

    [Fact]
    public async Task StoreAvailabilityParsesLookupResultCount()
    {
        var handler = new FakeHttpMessageHandler(request =>
        {
            var query = request.RequestUri!.Query;
            if (query.Contains("bundleId=com.present"))
                return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("""{"resultCount":1,"results":[{"trackName":"Present"}]}""") };
            if (query.Contains("bundleId=com.removed"))
                return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("""{"resultCount":0,"results":[]}""") };
            return new HttpResponseMessage(HttpStatusCode.InternalServerError);
        });
        var http = new HttpClient(handler);
        Assert.True(await StoreAvailability.CheckAsync("com.present", "ru", http));
        Assert.False(await StoreAvailability.CheckAsync("com.removed", "ru", http));
        Assert.Null(await StoreAvailability.CheckAsync("com.error", "ru", http));
    }

    [Fact]
    public void WindowsReaderLoadsBundledLibraries()
    {
        if (!OperatingSystem.IsWindows()) return;
        var dir = Environment.GetEnvironmentVariable("IPA_WINDOWS_TOOLS_DIR");
        if (string.IsNullOrEmpty(dir)) return;
        var optionsXml = WindowsOffloadedReader.SelfTestPlistXml(dir!);
        Assert.Contains("ApplicationType", optionsXml);
        Assert.Contains("ShowPlaceholders", optionsXml);
        Assert.Contains("User", optionsXml);
        var error = Assert.Throws<OffloadedAppsException>(() =>
            WindowsOffloadedReader.Read(dir!, "00000000-0000000000000001", DeviceTransport.Usb));
        Assert.DoesNotContain("Не удалось загрузить", error.Message);
        Assert.DoesNotContain("нет функции", error.Message);
        Assert.DoesNotContain("нет libplist", error.Message);
    }
}
