using System.Net;
using System.Text;
using IPAInstaller.Core;

namespace IPAInstaller.Core.Tests;

public class EngineAndMiscTests
{
    private static HttpResponseMessage Json(string json, HttpStatusCode status = HttpStatusCode.OK) =>
        new(status) { Content = new StringContent(json, Encoding.UTF8, "application/json") };

    [Fact]
    public async Task StatusAndDevicesDecode()
    {
        var handler = new FakeHttpMessageHandler(request =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path.EndsWith("/api/status"))
            {
                return Json("""
{"authenticated":true,"activeAccountId":"acc1","version":"2.8.1b-webGUI",
 "account":{"id":"acc1","email":"one@example.com","authenticated":true,"active":true},
 "accounts":[{"id":"acc1","email":"one@example.com","authenticated":true,"active":true},
             {"id":"acc2","email":"two@example.com","authenticated":true,"active":false}]}
""");
            }
            if (path.EndsWith("/api/install/devices"))
            {
                return Json("""
{"success":true,"devices":[
 {"udid":"U1","name":"iPhone","productVersion":"27.2","usb":true,"wireless":true,"batteryPercent":87},
 {"udid":"U2","name":"iPad","productVersion":"27.2","network":true,"wireless":true,"batteryPercent":30}
]}
""");
            }
            return Json("{}");
        });
        using var client = new EngineClient("http://127.0.0.1:1234", new HttpClient(handler));
        var status = await client.StatusAsync();
        Assert.True(status.Authenticated);
        Assert.Equal("one@example.com", status.ActiveAccount!.Email);
        Assert.Equal(2, status.SignedInAccounts.Count);
        Assert.Equal("2.8.1b-webGUI", status.Version);

        var devices = await client.DevicesAsync();
        Assert.Equal(2, devices.Count);
        Assert.Equal(DeviceTransport.Usb, devices[0].Transport);
        Assert.Equal(87, devices[0].BatteryPercent);
        Assert.Equal(DeviceTransport.Network, devices[1].Transport);
        Assert.Equal(30, devices[1].BatteryPercent);
    }

    [Fact]
    public async Task LoginDownloadAndCancelUseExpectedEndpointsAndBodies()
    {
        string? loginBody = null;
        string? downloadBody = null;
        var handler = new FakeHttpMessageHandler(request =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path.EndsWith("/api/auth/login"))
            {
                loginBody = request.Content!.ReadAsStringAsync().Result;
                return Json("""{"success":true,"authCodeRequired":true,"loginAttemptId":"att1"}""");
            }
            if (path.EndsWith("/api/download"))
            {
                downloadBody = request.Content!.ReadAsStringAsync().Result;
                return Json("""{"success":true,"jobId":"job_1","queued":true}""");
            }
            if (path.EndsWith("/api/download/status"))
            {
                return Json("""{"id":"job_1","status":"downloading","bytesRead":10,"totalBytes":100,"speed":"1 МБ/с"}""");
            }
            if (path.EndsWith("/api/queue/cancel"))
            {
                return Json("""{"success":true}""");
            }
            if (path.EndsWith("/api/auth/revoke"))
            {
                return Json("""{"success":true}""");
            }
            return Json("{}");
        });
        using var client = new EngineClient("http://127.0.0.1:1234", new HttpClient(handler));
        var login = await client.LoginAsync("user@example.com", "secret", null, null);
        Assert.True(login.AuthCodeRequired);
        Assert.Equal("att1", login.LoginAttemptId);
        Assert.Contains("user@example.com", loginBody);
        Assert.Contains("secret", loginBody);

        var jobId = await client.StartDownloadAsync("acc1", 42, "com.a", "App", "/tmp/downloads");
        Assert.Equal("job_1", jobId);
        Assert.Contains("\"accountId\":\"acc1\"", downloadBody);
        Assert.Contains("\"appId\":42", downloadBody);
        Assert.Contains("\"platform\":\"iphone\"", downloadBody);

        var status = await client.DownloadStatusAsync("job_1");
        Assert.Equal("downloading", status.Status);
        Assert.Equal("1 МБ/с", status.Speed);

        await client.CancelDownloadAsync("job_1");
        await client.RevokeAsync("acc1");
    }

    [Fact]
    public async Task PurchasesAndErrorsMapToEngineException()
    {
        var handler = new FakeHttpMessageHandler(request =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path.EndsWith("/api/purchases"))
            {
                var query = request.RequestUri.Query;
                if (query.Contains("accountId=bad"))
                    return Json("""{"success":false,"message":"you must select an authenticated Apple ID account"}""");
                return Json("""{"success":true,"count":1,"items":[{"appId":1,"bundleId":"com.a","name":"A","version":"1.0","platforms":["iphone"]}]}""");
            }
            if (path.EndsWith("/api/status"))
                return Json("not json");
            return Json("{}", HttpStatusCode.InternalServerError);
        });
        using var client = new EngineClient("http://127.0.0.1:1234", new HttpClient(handler));
        var purchases = await client.PurchasesAsync("acc1", true);
        Assert.Single(purchases.Items);
        Assert.Equal("com.a", purchases.Items[0].BundleId);
        var error = await Assert.ThrowsAsync<EngineException>(() => client.PurchasesAsync("bad", false));
        Assert.Contains("authenticated", error.Message);
        var statusError = await Assert.ThrowsAsync<EngineException>(() => client.StatusAsync());
        Assert.Equal("Не удалось разобрать ответ движка", statusError.Message);
    }

    [Fact]
    public void DeviceInfoTransportPrefersUsbOverNetwork()
    {
        var usb = System.Text.Json.JsonSerializer.Deserialize<DeviceInfo>("""{"udid":"U1","name":"iPhone","usb":true,"wireless":true}""", new System.Text.Json.JsonSerializerOptions { PropertyNameCaseInsensitive = true })!;
        var wifi = System.Text.Json.JsonSerializer.Deserialize<DeviceInfo>("""{"udid":"U2","name":"iPhone","network":true,"wireless":true}""", new System.Text.Json.JsonSerializerOptions { PropertyNameCaseInsensitive = true })!;
        Assert.Equal(DeviceTransport.Usb, usb.Transport);
        Assert.Equal(DeviceTransport.Network, wifi.Transport);
    }

    [Fact]
    public async Task UpdateServiceChecksLatestRedirectAndComparesVersions()
    {
        Assert.Equal("0.6.0", UpdateService.ParseTagFromLocation("https://github.com/alebastr12/iphone-ipa-installer/releases/tag/v0.6.0"));
        Assert.Null(UpdateService.ParseTagFromLocation("https://github.com/alebastr12/iphone-ipa-installer/releases"));
        var handler = new FakeHttpMessageHandler(_ =>
        {
            var response = new HttpResponseMessage(HttpStatusCode.Found);
            response.Headers.Location = new Uri("/releases/tag/v0.6.0", UriKind.Relative);
            return response;
        });
        var service = new UpdateService(new HttpClient(handler));
        var update = await service.CheckAsync("0.5.0");
        Assert.NotNull(update);
        Assert.Equal("0.6.0", update!.Version);
        Assert.Equal("https://github.com/alebastr12/iphone-ipa-installer/releases/tag/v0.6.0", update.ReleaseUrl);
        Assert.Equal("IPAInstaller-Setup-0.6.0-win-x64.exe", update.AssetName);
        Assert.Equal("https://github.com/alebastr12/iphone-ipa-installer/releases/download/v0.6.0/IPAInstaller-Setup-0.6.0-win-x64.exe", update.InstallerUrl);
        Assert.Equal("https://github.com/alebastr12/iphone-ipa-installer/releases/download/v0.6.0/IPAInstaller-Setup-0.6.0-win-x64.exe.sha256", update.InstallerChecksumUrl);
        Assert.Null(await service.CheckAsync("0.6.0"));
        Assert.Null(await service.CheckAsync("0.7.0"));
    }

    [Fact]
    public void StringsFormatPhasesAndBytes()
    {
        var text = Strings.PhaseText(new DownloadingPhase(120L * 1024 * 1024, 350L * 1024 * 1024, "2 МБ/с"));
        Assert.Contains("34%", text);
        Assert.Contains("/", text);
        Assert.Contains("МБ", text);
        Assert.Contains("2 МБ/с", text);
        Assert.Equal("350 МБ", Strings.ByteText(350L * 1024 * 1024));
        Assert.Equal("На iPad 1.2", Strings.RowInstalled("1.2", "iPad"));
        Assert.Equal("На iPad 1.0 → 2.0", Strings.RowUpdate("1.0", "2.0", "iPad"));
        Assert.Equal("Не установлено на iPad", Strings.FilterNotInstalled("iPad"));
        Assert.Equal("Повторить неудачные (2)", Strings.RetryFailed(2));
        Assert.Equal("Готово: установлено 1, ошибок 2", Strings.Summary(new QueueSummary(1, 0, 2, 0)));
    }

    [Fact]
    public void VersionComparerComparesNumericSegments()
    {
        Assert.True(VersionComparer.Compare("1.10", "1.9") > 0);
        Assert.True(VersionComparer.Compare("2.0", "2.0.0") == 0);
        Assert.True(VersionComparer.Compare("1.0", "1.0.1") < 0);
        Assert.True(VersionComparer.Compare("1.0a", "1.0b") < 0);
    }

    [Fact]
    public void DiagnosticsAndUnicornCacheSummary()
    {
        using var temp = new TempDir();
        var device = new DeviceInfo { Udid = "U1", Name = "iPad", ProductVersion = "27.2", ProductType = "iPad13,4", Network = true, Wireless = true, BatteryPercent = 30 };
        var text = Diagnostics.Text("0.5.0", "2.8.1b-webGUI", "/h", "/h/tools", device, 5, 2, new[] { "err" }, false);
        Assert.Contains("0.5.0", text);
        Assert.Contains("Wi-Fi", text);
        Assert.Contains("30%", text);
        Assert.Contains("Приложений на устройстве: 5", text);
        Assert.Contains("Аккаунтов Apple ID: 2", text);
        Assert.Contains("netmuxd (Wi-Fi): не запущен", text);
        Assert.DoesNotContain("iPhone", text);

        var root = Path.Combine(temp.Path, "unicorn");
        var dir = Path.Combine(root, "2.1.4", "abc");
        Directory.CreateDirectory(dir);
        File.WriteAllBytes(Path.Combine(dir, "libunicorn.2.dylib"), new byte[2 * 1024 * 1024]);
        var summary = Diagnostics.UnicornCacheSummary(root);
        Assert.Contains("2.1.4", summary);
        Assert.Contains("libunicorn", summary);
        Assert.Contains("МБ", summary);
        Assert.Null(Diagnostics.UnicornCacheSummary(Path.Combine(temp.Path, "empty")));
    }

    [Fact]
    public async Task SettingsStoreRoundTrips()
    {
        using var temp = new TempDir();
        var path = Path.Combine(temp.Path, "settings.json");
        var store = new SettingsStore(path);
        var loaded = store.Load();
        Assert.Null(loaded.SelectedDeviceUdid);
        store.Save(new AppSettings { SelectedDeviceUdid = "U1", SelectedAccountId = "acc2" });
        var again = store.Load();
        Assert.Equal("U1", again.SelectedDeviceUdid);
        Assert.Equal("acc2", again.SelectedAccountId);
    }

    [Fact]
    public void IconLoaderExtractsArtworkUrl()
    {
        Assert.Equal("https://x/512.png", IconLoader.ArtworkUrlFromLookupJson("""{"resultCount":1,"results":[{"artworkUrl100":"https://x/100.png","artworkUrl512":"https://x/512.png"}]}"""));
        Assert.Equal("https://x/100.png", IconLoader.ArtworkUrlFromLookupJson("""{"resultCount":1,"results":[{"artworkUrl100":"https://x/100.png"}]}"""));
        Assert.Null(IconLoader.ArtworkUrlFromLookupJson("""{"resultCount":0,"results":[]}"""));
    }

    [Fact]
    public void EngineServerArgumentsAndProbeUri()
    {
        Assert.Equal(new[] { "gui", "--no-browser", "--host", "127.0.0.1", "--port", "5555" }, EngineServer.LaunchArguments(5555));
        Assert.Equal("http://127.0.0.1:5555/", EngineServer.ReadinessProbeUri("http://127.0.0.1:5555").ToString());
        Assert.True(EngineServer.FreePort() > 0);
    }
}


public class UpdateDownloadTests
{
    private sealed class SyncProgress : IProgress<double>
    {
        public List<double> Values { get; } = new();
        public void Report(double value) => Values.Add(value);
    }

    private static string Sha256Hex(byte[] data) => Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(data)).ToLowerInvariant();

    [Fact]
    public void ExtractSha256FindsHashInChecksumFile()
    {
        var hash = new string('a', 64);
        Assert.Equal(hash, UpdateService.ExtractSha256(hash + "  IPAInstaller-Setup-0.6.0-win-x64.exe\n"));
        Assert.Equal(new string('b', 64), UpdateService.ExtractSha256("SHA256 (" + new string('b', 64) + ")"));
        Assert.Null(UpdateService.ExtractSha256("not a hash"));
        Assert.Null(UpdateService.ExtractSha256(""));
    }

    [Fact]
    public async Task DownloadInstallerVerifiesChecksumAndReportsProgress()
    {
        using var temp = new TempDir();
        var payload = System.Text.Encoding.UTF8.GetBytes(new string('x', 200_000));
        var hash = Sha256Hex(payload);
        var handler = new FakeHttpMessageHandler(request =>
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path.EndsWith(".sha256"))
                return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent($"{hash}  IPAInstaller-Setup-0.6.0-win-x64.exe") };
            if (path.EndsWith(".exe"))
                return new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(payload) };
            return new HttpResponseMessage(HttpStatusCode.NotFound);
        });
        var service = new UpdateService(new HttpClient(handler));
        var update = new UpdateInfo("0.6.0", "https://example/release",
            "https://example/releases/download/v0.6.0/IPAInstaller-Setup-0.6.0-win-x64.exe",
            "https://example/releases/download/v0.6.0/IPAInstaller-Setup-0.6.0-win-x64.exe.sha256",
            "IPAInstaller-Setup-0.6.0-win-x64.exe");
        var progress = new SyncProgress();
        var path = await service.DownloadInstallerAsync(update, Path.Combine(temp.Path, "updates"), progress);
        Assert.True(File.Exists(path));
        Assert.Equal(payload, await File.ReadAllBytesAsync(path));
        Assert.False(File.Exists(path + ".download"));
        Assert.Contains(1.0, progress.Values);
        Assert.Equal(2, handler.Requests.Count);
    }

    [Fact]
    public async Task DownloadInstallerRejectsChecksumMismatchAndCleansUp()
    {
        using var temp = new TempDir();
        var payload = System.Text.Encoding.UTF8.GetBytes("installer-bytes");
        var wrongHash = new string('0', 64);
        var handler = new FakeHttpMessageHandler(request =>
        {
            if (request.RequestUri!.AbsolutePath.EndsWith(".sha256"))
                return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent($"{wrongHash}  file.exe") };
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(payload) };
        });
        var service = new UpdateService(new HttpClient(handler));
        var updatesDir = Path.Combine(temp.Path, "updates");
        var update = new UpdateInfo("0.6.0", "https://example/release", "https://example/file.exe", "https://example/file.exe.sha256", "file.exe");
        var error = await Assert.ThrowsAsync<UpdateException>(() => service.DownloadInstallerAsync(update, updatesDir));
        Assert.Contains("не совпадает", error.Message);
        Assert.Empty(Directory.EnumerateFileSystemEntries(updatesDir));
    }

    [Fact]
    public async Task DownloadInstallerRejectsInvalidChecksumResponse()
    {
        using var temp = new TempDir();
        var handler = new FakeHttpMessageHandler(_ => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("bad") });
        var service = new UpdateService(new HttpClient(handler));
        var update = new UpdateInfo("0.6.0", "https://example/release", "https://example/file.exe", "https://example/file.exe.sha256", "file.exe");
        var error = await Assert.ThrowsAsync<UpdateException>(() =>
            service.DownloadInstallerAsync(update, Path.Combine(temp.Path, "updates")));
        Assert.Contains("контрольную сумму", error.Message);
    }
}
