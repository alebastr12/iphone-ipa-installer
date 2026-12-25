using System.IO.Compression;
using System.Net;
using System.Security;
using System.Text;
using IPAInstaller.Core;

namespace IPAInstaller.Core.Tests;

public sealed class TempDir : IDisposable
{
    public string Path { get; }

    public TempDir()
    {
        Path = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "ipa-tests-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(Path);
    }

    public void Dispose()
    {
        try { Directory.Delete(Path, true); } catch { }
    }
}

public static class TestFixtures
{
    public const string BinaryInfoPlistBase64 =
        "YnBsaXN0MDDWAQIDBAUGBwgJCgsMXxATQ0ZCdW5kbGVEaXNwbGF5TmFtZV8QEkNGQnVuZGxlRXhlY3V0YWJsZV8QEkNGQnVuZGxlSWRlbnRpZmllcl8QGkNGQnVuZGxlU2hvcnRWZXJzaW9uU3RyaW5nXxAPQ0ZCdW5kbGVWZXJzaW9uXxAQTWluaW11bU9TVmVyc2lvblpCaW5hcnkgQXBwVkJpbkFwcF8QEXJ1LmV4YW1wbGUuYmluYXJ5VTIuMy40UzIzNFQxNS4wCBUrQFVyhJeiqb3DxwAAAAAAAAEBAAAAAAAAAA0AAAAAAAAAAAAAAAAAAADM";

    public static string InfoPlistXml(string bundleId, string name, string version, string build, string executable,
        string? minimumOS = null)
    {
        var minOs = minimumOS == null ? "" : $"<key>MinimumOSVersion</key><string>{Esc(minimumOS)}</string>";
        return $"""
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>{Esc(bundleId)}</string>
  <key>CFBundleDisplayName</key><string>{Esc(name)}</string>
  <key>CFBundleShortVersionString</key><string>{Esc(version)}</string>
  <key>CFBundleVersion</key><string>{Esc(build)}</string>
  <key>CFBundleExecutable</key><string>{Esc(executable)}</string>
  {minOs}
</dict>
</plist>
""";
    }

    public static string Esc(string value) => SecurityElement.Escape(value) ?? value;

    public static string MakeIpa(
        string path,
        string bundleId = "ru.example.app",
        string name = "Example",
        string version = "1.2.3",
        string build = "123",
        string executable = "Example",
        string? minimumOS = "15.0",
        bool embeddedSinf = true,
        long? itemId = null,
        bool binaryInfo = false,
        string? bundleIdOverride = null)
    {
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(path)!);
        if (File.Exists(path)) File.Delete(path);
        using var archive = ZipFile.Open(path, ZipArchiveMode.Create);
        var infoEntry = archive.CreateEntry($"Payload/{executable}.app/Info.plist");
        using (var stream = infoEntry.Open())
        {
            var bytes = binaryInfo
                ? Convert.FromBase64String(BinaryInfoPlistBase64)
                : Encoding.UTF8.GetBytes(InfoPlistXml(bundleIdOverride ?? bundleId, name, version, build, executable, minimumOS));
            stream.Write(bytes);
        }
        if (embeddedSinf)
        {
            var sinf = archive.CreateEntry($"Payload/{executable}.app/SC_Info/{executable}.sinf");
            using var stream = sinf.Open();
            stream.Write(Encoding.UTF8.GetBytes("SINF"));
        }
        if (itemId != null)
        {
            var meta = archive.CreateEntry("iTunesMetadata.plist");
            using var stream = meta.Open();
            var xml = $"""
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>itemId</key><integer>{itemId.Value}</integer></dict></plist>
""";
            stream.Write(Encoding.UTF8.GetBytes(xml));
        }
        return path;
    }

    public static PurchaseItem Purchase(long appId, string bundleId, string name, string? version = "1.0",
        bool? hidden = null, params string[] platforms)
    {
        return new PurchaseItem
        {
            AppId = appId,
            BundleId = bundleId,
            Name = name,
            Version = version,
            HiddenFromStorefront = hidden,
            Platforms = platforms.Length == 0 ? new List<string> { "iphone" } : platforms.ToList(),
        };
    }

    public static LibraryEntry Entry(string bundleId, string version = "1.0", long? appId = null, string? name = null,
        long size = 1000, bool hasEmbeddedSinf = true, string? fileName = null)
    {
        return new LibraryEntry
        {
            BundleId = bundleId,
            AppId = appId,
            Name = name ?? bundleId,
            Version = version,
            Build = "1",
            Executable = "App",
            FileName = fileName ?? $"{bundleId}.ipa",
            Size = size,
            HasEmbeddedSinf = hasEmbeddedSinf,
            AddedAt = 1,
        };
    }

    public static AppRow Row(string id = "app:1", long? appId = 1, string bundleId = "ru.example.app",
        string name = "Example", RowState? state = null, LibraryEntry? library = null, PurchaseItem? purchase = null,
        string? installed = null, string? target = "1.0", string? accountId = "acc", string? accountEmail = "a@example.com")
    {
        return new AppRow
        {
            Id = id,
            AppId = appId,
            BundleId = bundleId,
            Name = name,
            TargetVersion = target,
            InstalledVersion = installed,
            State = state ?? RowState.InLibrary("1.0"),
            IsInActivePurchases = true,
            IsHiddenPurchase = purchase?.HiddenFromStorefront == true,
            Purchase = purchase,
            Library = library,
            AccountId = accountId,
            AccountEmail = accountEmail,
        };
    }
}

public sealed class FakeEngine : IEngineClient
{
    public List<(long AppId, string? BundleId, string Dir)> Started { get; } = new();
    public List<string> Cancelled { get; } = new();
    private readonly Queue<Func<string, string>> _scripts = new();
    private readonly Dictionary<string, Queue<DownloadJobDto>> _jobs = new();
    private int _jobCounter;
    private bool _hangDownload;

    public void ConfigureHangingDownload()
    {
        _hangDownload = true;
    }

    public void ConfigureNextDownload(Func<string, string> makeIpa)
    {
        _scripts.Enqueue(makeIpa);
    }

    public void ConfigureErrorDownload(string error)
    {
        _scripts.Enqueue(_ => throw new EngineException(error));
    }

    public async Task<string> StartDownloadAsync(string accountId, long appId, string? bundleId, string appName,
        string outputDirectory, CancellationToken ct = default)
    {
        Started.Add((appId, bundleId, outputDirectory));
        Directory.CreateDirectory(outputDirectory);
        var jobId = $"job_{++_jobCounter}";
        if (_hangDownload)
        {
            File.WriteAllText(Path.Combine(outputDirectory, "partial.ipa.tmp"), "partial");
            _jobs[jobId] = new Queue<DownloadJobDto>(new[]
            {
                new DownloadJobDto { Id = jobId, Status = "downloading", BytesRead = 10, TotalBytes = 100, Progress = 0.1 },
            });
            await Task.CompletedTask;
            return jobId;
        }
        if (_scripts.Count == 0)
            throw new EngineException("Нет сценария загрузки");
        var make = _scripts.Dequeue();
        var queue = new Queue<DownloadJobDto>();
        try
        {
            var path = make(outputDirectory);
            queue.Enqueue(new DownloadJobDto { Id = jobId, Status = "downloading", BytesRead = 50, TotalBytes = 100, Progress = 0.5 });
            queue.Enqueue(new DownloadJobDto { Id = jobId, Status = "completed", BytesRead = 100, TotalBytes = 100, Progress = 1, OutputPath = path });
        }
        catch (EngineException error)
        {
            queue.Enqueue(new DownloadJobDto { Id = jobId, Status = "error", Error = error.Message });
        }
        _jobs[jobId] = queue;
        await Task.CompletedTask;
        return jobId;
    }

    public Task<DownloadJobDto> DownloadStatusAsync(string jobId, CancellationToken ct = default)
    {
        var queue = _jobs[jobId];
        if (queue.Count > 1) return Task.FromResult(queue.Dequeue());
        return Task.FromResult(queue.Peek());
    }

    public Task CancelDownloadAsync(string jobId, CancellationToken ct = default)
    {
        Cancelled.Add(jobId);
        return Task.CompletedTask;
    }

    public Task<EngineStatus> StatusAsync(CancellationToken ct = default) => throw new NotSupportedException();
    public Task<LoginResponse> LoginAsync(string email, string password, string? authCode, string? loginAttemptId, CancellationToken ct = default) => throw new NotSupportedException();
    public Task RevokeAsync(string accountId, CancellationToken ct = default) => Task.CompletedTask;
    public Task<PurchasesResponse> PurchasesAsync(string accountId, bool refresh, CancellationToken ct = default) => throw new NotSupportedException();
    public Task<List<DeviceInfo>> DevicesAsync(CancellationToken ct = default) => throw new NotSupportedException();
}

public sealed class FakeDevice : IDeviceService
{
    public sealed record Call(string Udid, string IpaPath, IReadOnlyList<string> SinfPaths, string? MetadataPath, DeviceTransport Transport);

    public List<Call> Installed { get; } = new();
    public Queue<Exception> ErrorsToThrow { get; } = new();
    public List<string> LinesToEmit { get; } = new();
    public bool HangInstall { get; set; }
    public List<InstalledApp> Apps { get; set; } = new();
    public Exception? ListError { get; set; }

    public Task<List<InstalledApp>> InstalledAppsAsync(string udid, DeviceTransport transport, CancellationToken ct = default)
    {
        if (ListError != null) throw ListError;
        return Task.FromResult(Apps);
    }

    public async Task<string> InstallAsync(string udid, string ipaPath, IReadOnlyList<string> sinfPaths, string? metadataPath,
        DeviceTransport transport, Action<string>? onLine = null, CancellationToken ct = default)
    {
        Installed.Add(new Call(udid, ipaPath, sinfPaths.ToList(), metadataPath, transport));
        if (HangInstall)
            await Task.Delay(TimeSpan.FromSeconds(5), ct);
        if (ErrorsToThrow.Count > 0)
            throw ErrorsToThrow.Dequeue();
        foreach (var line in LinesToEmit) onLine?.Invoke(line);
        return "Install: Complete";
    }
}

public sealed class StubRunner : IProcessRunner
{
    public sealed record Call(string Executable, IReadOnlyList<string> Arguments, IReadOnlyDictionary<string, string>? Environment);

    public List<Call> Calls { get; } = new();
    public Queue<ProcessResult> Results { get; } = new();
    public Exception? ErrorToThrow { get; set; }

    public Task<ProcessResult> RunAsync(string executable, IReadOnlyList<string> arguments, TimeSpan? timeout = null,
        IReadOnlyDictionary<string, string>? environment = null, Action<string>? onLine = null, CancellationToken ct = default)
    {
        Calls.Add(new Call(executable, arguments.ToList(), environment));
        if (ErrorToThrow != null) throw ErrorToThrow;
        if (Results.Count == 0) throw new InvalidOperationException("Нет результата в StubRunner");
        return Task.FromResult(Results.Dequeue());
    }
}

public sealed class FakeHttpMessageHandler : HttpMessageHandler
{
    public Func<HttpRequestMessage, HttpResponseMessage> Handler { get; set; }
    public List<HttpRequestMessage> Requests { get; } = new();

    public FakeHttpMessageHandler(Func<HttpRequestMessage, HttpResponseMessage> handler)
    {
        Handler = handler;
    }

    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        Requests.Add(request);
        return Task.FromResult(Handler(request));
    }
}


public static class OffloadedFixtures
{
    public static string LookupXml() => """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>com.installed.app</key>
  <dict>
    <key>CFBundleIdentifier</key><string>com.installed.app</string>
    <key>CFBundleDisplayName</key><string>Installed</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
  </dict>
  <key>com.offloaded.app</key>
  <dict>
    <key>CFBundleIdentifier</key><string>com.offloaded.app</string>
    <key>CFBundleDisplayName</key><string>Offloaded App</string>
    <key>IsPlaceholder</key><true/>
    <key>IsDemotedApp</key><true/>
  </dict>
  <key>com.offloaded.only</key>
  <dict>
    <key>CFBundleIdentifier</key><string>com.offloaded.only</string>
    <key>CFBundleName</key><string>Only Offloaded</string>
    <key>IsPlaceholder</key><true/>
  </dict>
</dict>
</plist>
""";
}
