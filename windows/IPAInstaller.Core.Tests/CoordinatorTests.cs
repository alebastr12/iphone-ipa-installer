using IPAInstaller.Core;

namespace IPAInstaller.Core.Tests;

public class CoordinatorTests
{
    private static async Task<AppRow> MakeLibraryRow(LibraryStore store, TempDir temp, string bundleId = "ru.nspk.sbpay",
        string name = "СБПэй", string version = "1.11.8", long appId = 1574648369)
    {
        var src = TestFixtures.MakeIpa(Path.Combine(temp.Path, $"src-{Guid.NewGuid():N}.ipa"), bundleId, name, version);
        var meta = IpaMetadataReader.Read(src);
        var entry = await store.ImportIpaAsync(src, meta, appId, null, null, Array.Empty<string>(), null, null, "imazing");
        return TestFixtures.Row($"app:{appId}", appId, bundleId, name,
            RowState.InLibrary(version), entry, target: version);
    }

    [Fact]
    public async Task InstallsFromLibraryAndSkipsInstalled()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var row = await MakeLibraryRow(store, temp);
        var skipped = TestFixtures.Row("app:2", 2, "com.x", "X", RowState.Installed("1.0", "1.0"), target: "1.0", installed: "1.0");
        var engine = new FakeEngine();
        var device = new FakeDevice();
        var coord = new InstallCoordinator(engine, device, store, TimeSpan.FromMilliseconds(10));
        var updates = new List<JobUpdate>();
        var summary = await coord.RunAsync(new[]
        {
            new InstallRequest(row, "acc", "U1"),
            new InstallRequest(skipped, "acc", "U1"),
        }, u => updates.Add(u));
        Assert.Equal(1, summary.Installed);
        Assert.Equal(1, summary.Skipped);
        Assert.Equal(0, summary.Failed);
        Assert.Single(device.Installed);
        Assert.Equal("ru.nspk.sbpay.ipa", Path.GetFileName(device.Installed[0].IpaPath));
        Assert.Contains(updates, u => u.RowId == "app:1574648369" && u.Phase is DonePhase);
        Assert.Contains(updates, u => u.RowId == "app:2" && u.Phase is SkippedPhase { Reason: "уже установлено" });
    }

    [Fact]
    public async Task DownloadsMissingAppThenAdoptsAndInstalls()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var engine = new FakeEngine();
        engine.ConfigureNextDownload(dir =>
        {
            var path = Path.Combine(dir, "СберБанк_12.15.0.ipa");
            return TestFixtures.MakeIpa(path, "ru.sberbank.onlineiphone", "СберБанк", "12.15.0", "245", "Sber", embeddedSinf: true);
        });
        var hidden = new PurchaseItem
        {
            AppId = 492224193, BundleId = "", Name = "СберБанк Онлайн", Platforms = new List<string> { "iphone" },
            HiddenFromStorefront = true,
        };
        var row = TestFixtures.Row("app:acc:492224193", 492224193, "", "СберБанк Онлайн",
            RowState.NotDownloaded(null), null, hidden, target: null);
        var device = new FakeDevice();
        device.LinesToEmit.AddRange(new[] { "Install: InstallingApplication (60%)", "Install: Complete" });
        var coord = new InstallCoordinator(engine, device, store, TimeSpan.FromMilliseconds(10));
        var updates = new List<JobUpdate>();
        var summary = await coord.RunAsync(new[] { new InstallRequest(row, "acc", "U1") }, u => updates.Add(u));
        Assert.Equal(1, summary.Installed);
        Assert.Single(engine.Started);
        Assert.Equal(492224193, engine.Started[0].AppId);
        Assert.Single(device.Installed);
        Assert.Contains(updates, u => u.Phase == new InstallingPhase(0.6, "InstallingApplication"));
        Assert.Contains(updates, u => u.Phase is DonePhase);
        var entries = await store.LoadAsync();
        Assert.True(entries.ContainsKey("ru.sberbank.onlineiphone"));
    }

    [Fact]
    public async Task DownloadFailureDoesNotStopQueue()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var ok = await MakeLibraryRow(store, temp);
        var failing = TestFixtures.Row("app:1", 1, "com.hidden", "СберБанк Онлайн", RowState.NotDownloaded(null), target: null);
        var engine = new FakeEngine();
        engine.ConfigureErrorDownload("HTTP 500");
        var device = new FakeDevice();
        var coord = new InstallCoordinator(engine, device, store, TimeSpan.FromMilliseconds(10));
        var updates = new List<JobUpdate>();
        var summary = await coord.RunAsync(new[]
        {
            new InstallRequest(failing, "acc", "U1"),
            new InstallRequest(ok, "acc", "U1"),
        }, u => updates.Add(u));
        Assert.Equal(1, summary.Installed);
        Assert.Equal(1, summary.Failed);
        Assert.Single(device.Installed);
        var failed = updates.Last(u => u.RowId == "app:1" && u.Phase is FailedPhase);
        var phase = Assert.IsType<FailedPhase>(failed.Phase);
        Assert.Equal(ErrorText.DownloadMessage("HTTP 500", "СберБанк Онлайн"), phase.Message);
        Assert.Equal("HTTP 500", phase.Log);
    }

    [Fact]
    public async Task CancellationDuringDownloadCancelsJobAndCleansPartialFile()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var engine = new FakeEngine();
        engine.ConfigureHangingDownload();
        var row = TestFixtures.Row("app:5", 5, "com.app", "Приложение", RowState.NotDownloaded(null), target: null);
        var device = new FakeDevice();
        var coord = new InstallCoordinator(engine, device, store, TimeSpan.FromMilliseconds(500));
        var updates = new List<JobUpdate>();
        using var cts = new CancellationTokenSource();
        var task = coord.RunAsync(new[] { new InstallRequest(row, "acc", "U1") }, u => updates.Add(u), cts.Token);
        await Task.Delay(150);
        cts.Cancel();
        var summary = await task;
        Assert.Equal(1, summary.Cancelled);
        Assert.Equal(0, summary.Failed);
        Assert.Contains("job_1", engine.Cancelled);
        Assert.Empty(Directory.Exists(store.DownloadsDirectory) ? Directory.EnumerateFileSystemEntries(store.DownloadsDirectory) : Array.Empty<string>());
        Assert.IsType<CancelledPhase>(updates.Last().Phase);
    }

    [Fact]
    public async Task NetworkInstallRetriesOnceAfterConnectionFailure()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var row = await MakeLibraryRow(store, temp);
        var device = new FakeDevice();
        device.ErrorsToThrow.Enqueue(new DeviceInstallException("conn", "Could not connect to lockdownd: Mux error (-8)"));
        var coord = new InstallCoordinator(new FakeEngine(), device, store, TimeSpan.FromMilliseconds(10), TimeSpan.FromMilliseconds(10));
        var updates = new List<JobUpdate>();
        var summary = await coord.RunAsync(new[] { new InstallRequest(row, "acc", "U1", DeviceTransport.Network) }, u => updates.Add(u));
        Assert.Equal(1, summary.Installed);
        Assert.Equal(0, summary.Failed);
        Assert.Equal(2, device.Installed.Count);
        Assert.Contains(updates, u => u.Phase == new InstallingPhase(0, "повтор после обрыва связи"));
        Assert.IsType<DonePhase>(updates.Last().Phase);
    }

    [Fact]
    public async Task UsbAndNonConnectionFailuresDoNotRetry()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var row = await MakeLibraryRow(store, temp);
        var usbDevice = new FakeDevice();
        usbDevice.ErrorsToThrow.Enqueue(new DeviceInstallException("conn", "Could not connect to lockdownd: Mux error (-8)"));
        var usbCoord = new InstallCoordinator(new FakeEngine(), usbDevice, store, TimeSpan.FromMilliseconds(10), TimeSpan.FromMilliseconds(10));
        var usbSummary = await usbCoord.RunAsync(new[] { new InstallRequest(row, "acc", "U1", DeviceTransport.Usb) }, _ => { });
        Assert.Equal(1, usbSummary.Failed);
        Assert.Single(usbDevice.Installed);

        var netDevice = new FakeDevice();
        netDevice.ErrorsToThrow.Enqueue(new DeviceInstallException("locked", "device locked"));
        var netCoord = new InstallCoordinator(new FakeEngine(), netDevice, store, TimeSpan.FromMilliseconds(10), TimeSpan.FromMilliseconds(10));
        var netSummary = await netCoord.RunAsync(new[] { new InstallRequest(row, "acc", "U1", DeviceTransport.Network) }, _ => { });
        Assert.Equal(1, netSummary.Failed);
        Assert.Single(netDevice.Installed);
    }

    [Fact]
    public async Task RefreshLibraryDownloadsAndAdoptsWithoutInstalling()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var oldRow = await MakeLibraryRow(store, temp, "ru.avito.app", "Авито", "191.0", 417281773);
        var purchase = TestFixtures.Purchase(417281773, "ru.avito.app", "Авито", "200.5");
        var row = TestFixtures.Row("app:acc:417281773", 417281773, "ru.avito.app", "Авито",
            RowState.InLibrary("191.0"), oldRow.Library, purchase, target: "191.0");
        var engine = new FakeEngine();
        engine.ConfigureNextDownload(dir =>
        {
            var ipa = Path.Combine(dir, "Avito_200.5.ipa");
            return TestFixtures.MakeIpa(ipa, "ru.avito.app", "Авито", "200.5", "2005", "Avito");
        });
        var device = new FakeDevice();
        var coord = new InstallCoordinator(engine, device, store, TimeSpan.FromMilliseconds(10));
        var updates = new List<JobUpdate>();
        var summary = await coord.RefreshLibraryAsync(new LibraryRefreshRequest(row, "acc"), u => updates.Add(u));
        Assert.Equal(1, summary.Installed);
        Assert.Empty(device.Installed);
        var entries = await store.LoadAsync();
        Assert.Equal("200.5", entries["ru.avito.app"].Version);
        Assert.IsType<DonePhase>(updates.Last().Phase);
    }
}
