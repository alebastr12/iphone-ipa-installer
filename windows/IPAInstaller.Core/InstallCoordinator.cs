using System.Globalization;
using System.Text;

namespace IPAInstaller.Core;

public sealed class InstallProgressParser
{
    public bool SawComplete { get; private set; }

    public (double Progress, string Stage)? Consume(string line)
    {
        var trimmed = line.Trim();
        if (trimmed == "Install: Complete")
        {
            SawComplete = true;
            return (1.0, "Complete");
        }
        if (!trimmed.StartsWith("Install:", StringComparison.Ordinal) || !trimmed.EndsWith("%)", StringComparison.Ordinal))
            return null;
        var open = trimmed.LastIndexOf('(');
        if (open < 0 || open <= "Install:".Length) return null;
        var stage = trimmed["Install:".Length..open].Trim();
        var number = trimmed[(open + 1)..^2];
        if (!int.TryParse(number, NumberStyles.Integer, CultureInfo.InvariantCulture, out var percent))
            return null;
        return (percent / 100.0, stage);
    }
}

public sealed record InstallRequest(AppRow Row, string AccountId, string DeviceUdid, DeviceTransport Transport = DeviceTransport.Usb);

public sealed record LibraryRefreshRequest(AppRow Row, string AccountId);

public sealed class InstallCoordinator
{
    private readonly IEngineClient _engine;
    private readonly IDeviceService _device;
    private readonly LibraryStore _library;
    private readonly TimeSpan _pollInterval;
    private readonly TimeSpan _networkRetryDelay;

    public InstallCoordinator(IEngineClient engine, IDeviceService device, LibraryStore library,
        TimeSpan? pollInterval = null, TimeSpan? networkRetryDelay = null)
    {
        _engine = engine;
        _device = device;
        _library = library;
        _pollInterval = pollInterval ?? TimeSpan.FromMilliseconds(500);
        _networkRetryDelay = networkRetryDelay ?? TimeSpan.FromSeconds(2);
    }

    public async Task<QueueSummary> RunAsync(IReadOnlyList<InstallRequest> requests,
        Action<JobUpdate> onUpdate, CancellationToken ct = default)
    {
        var summary = new QueueSummary();
        var cancelledAll = false;

        foreach (var request in requests)
        {
            var row = request.Row;
            if (cancelledAll || ct.IsCancellationRequested)
            {
                cancelledAll = true;
                onUpdate(new JobUpdate(row.Id, new CancelledPhase()));
                summary.Cancelled++;
                continue;
            }

            if (row.State.Kind == RowStateKind.Installed)
            {
                onUpdate(new JobUpdate(row.Id, new SkippedPhase("уже установлено")));
                summary.Skipped++;
                continue;
            }
            if (row.State.Kind == RowStateKind.NewerOnDevice)
            {
                onUpdate(new JobUpdate(row.Id, new SkippedPhase("на устройстве более новая версия")));
                summary.Skipped++;
                continue;
            }

            onUpdate(new JobUpdate(row.Id, new QueuedPhase()));
            var entry = row.Library;
            string? downloadJobId = null;

            try
            {
                if (entry == null)
                {
                    if (row.AppId == null)
                    {
                        onUpdate(new JobUpdate(row.Id, new FailedPhase("Нет идентификатора приложения", "")));
                        summary.Failed++;
                        continue;
                    }
                    onUpdate(new JobUpdate(row.Id, new DownloadingPhase(0, 0, null)));
                    var accountId = request.AccountId;
                    var appId = row.AppId.Value;
                    var bundleId = row.BundleId;
                    var appName = row.Name;
                    var outputDirectory = _library.DownloadsDirectory;
                    var jobId = await Task.Run(() => _engine.StartDownloadAsync(accountId, appId, bundleId, appName, outputDirectory, CancellationToken.None), CancellationToken.None).ConfigureAwait(false);
                    downloadJobId = jobId;
                    ct.ThrowIfCancellationRequested();
                    var outputPath = await WaitForDownloadAsync(jobId, row.Id, onUpdate, ct).ConfigureAwait(false);
                    if (!File.Exists(outputPath))
                        throw new EngineException("Скачанный файл не найден");
                    var metadata = await Task.Run(() => IpaMetadataReader.Read(outputPath), ct).ConfigureAwait(false);
                    entry = await _library.AdoptDownloadedIpaAsync(outputPath, metadata, appId, accountId, ct).ConfigureAwait(false);
                    downloadJobId = null;
                }

                var ipaPath = _library.IpaPath(entry);
                var sinfPaths = entry.HasEmbeddedSinf ? new List<string>() : _library.ExternalSinfPaths(entry).ToList();
                var metadataPath = _library.ExternalMetadataPath(entry);

                onUpdate(new JobUpdate(row.Id, new InstallingPhase(0, null)));
                await InstallWithNetworkRetryAsync(request, ipaPath, sinfPaths, metadataPath, onUpdate, ct).ConfigureAwait(false);
                onUpdate(new JobUpdate(row.Id, new DonePhase()));
                summary.Installed++;
            }
            catch (OperationCanceledException)
            {
                if (downloadJobId != null)
                {
                    await CancelDownloadDetachedAsync(downloadJobId).ConfigureAwait(false);
                    CleanupDownloads();
                }
                onUpdate(new JobUpdate(row.Id, new CancelledPhase()));
                summary.Cancelled++;
                cancelledAll = true;
            }
            catch (DeviceInstallException error)
            {
                onUpdate(new JobUpdate(row.Id, new FailedPhase(error.Message, error.Log)));
                summary.Failed++;
            }
            catch (EngineException error)
            {
                if (downloadJobId != null)
                {
                    await CancelDownloadDetachedAsync(downloadJobId).ConfigureAwait(false);
                    CleanupDownloads();
                }
                onUpdate(new JobUpdate(row.Id, new FailedPhase(ErrorText.DownloadMessage(error.Message, row.Name), error.Message)));
                summary.Failed++;
            }
            catch (Exception error)
            {
                if (downloadJobId != null)
                {
                    await CancelDownloadDetachedAsync(downloadJobId).ConfigureAwait(false);
                    CleanupDownloads();
                }
                onUpdate(new JobUpdate(row.Id, new FailedPhase("Не удалось установить приложение. Подробности — в логе.", error.ToString())));
                summary.Failed++;
            }
        }

        return summary;
    }

    /// Скачивает последнюю версию приложения из App Store и заменяет ею IPA в библиотеке
    /// (без установки на устройство).
    public async Task<QueueSummary> RefreshLibraryAsync(LibraryRefreshRequest request,
        Action<JobUpdate> onUpdate, CancellationToken ct = default)
    {
        var summary = new QueueSummary();
        var row = request.Row;
        if (row.AppId == null)
        {
            onUpdate(new JobUpdate(row.Id, new FailedPhase("Нет идентификатора приложения", "")));
            summary.Failed++;
            return summary;
        }
        string? downloadJobId = null;
        onUpdate(new JobUpdate(row.Id, new QueuedPhase()));
        try
        {
            onUpdate(new JobUpdate(row.Id, new DownloadingPhase(0, 0, null)));
            var appId = row.AppId.Value;
            var jobId = await Task.Run(() => _engine.StartDownloadAsync(request.AccountId, appId, row.BundleId, row.Name,
                _library.DownloadsDirectory, CancellationToken.None), CancellationToken.None).ConfigureAwait(false);
            downloadJobId = jobId;
            ct.ThrowIfCancellationRequested();
            var outputPath = await WaitForDownloadAsync(jobId, row.Id, onUpdate, ct).ConfigureAwait(false);
            if (!File.Exists(outputPath))
                throw new EngineException("Скачанный файл не найден");
            var metadata = await Task.Run(() => IpaMetadataReader.Read(outputPath), ct).ConfigureAwait(false);
            await _library.AdoptDownloadedIpaAsync(outputPath, metadata, appId, request.AccountId, ct).ConfigureAwait(false);
            onUpdate(new JobUpdate(row.Id, new DonePhase()));
            summary.Installed++;
        }
        catch (OperationCanceledException)
        {
            if (downloadJobId != null)
            {
                await CancelDownloadDetachedAsync(downloadJobId).ConfigureAwait(false);
                CleanupDownloads();
            }
            onUpdate(new JobUpdate(row.Id, new CancelledPhase()));
            summary.Cancelled++;
        }
        catch (EngineException error)
        {
            if (downloadJobId != null)
            {
                await CancelDownloadDetachedAsync(downloadJobId).ConfigureAwait(false);
                CleanupDownloads();
            }
            onUpdate(new JobUpdate(row.Id, new FailedPhase(ErrorText.DownloadMessage(error.Message, row.Name), error.Message)));
            summary.Failed++;
        }
        catch (Exception error)
        {
            if (downloadJobId != null)
            {
                await CancelDownloadDetachedAsync(downloadJobId).ConfigureAwait(false);
                CleanupDownloads();
            }
            onUpdate(new JobUpdate(row.Id, new FailedPhase("Не удалось обновить IPA в библиотеке. Подробности — в логе.", error.ToString())));
            summary.Failed++;
        }
        return summary;
    }

    private async Task InstallWithNetworkRetryAsync(InstallRequest request, string ipaPath,
        IReadOnlyList<string> sinfPaths, string? metadataPath, Action<JobUpdate> onUpdate, CancellationToken ct)
    {
        var attempt = 0;
        while (true)
        {
            attempt++;
            var progressBox = new ProgressBox();
            try
            {
                await _device.InstallAsync(request.DeviceUdid, ipaPath, sinfPaths, metadataPath, request.Transport,
                    line =>
                    {
                        var progress = progressBox.Consume(line);
                        if (progress != null)
                        {
                            onUpdate(new JobUpdate(request.Row.Id, new InstallingPhase(progress.Value.Progress, progress.Value.Stage)));
                        }
                    }, ct).ConfigureAwait(false);
                return;
            }
            catch (DeviceInstallException error)
            {
                var raw = string.IsNullOrEmpty(error.Log) ? error.Message : error.Log;
                var canRetry = request.Transport == DeviceTransport.Network && attempt == 1 && ErrorText.IsConnectionFailure(raw);
                if (!canRetry) throw;
                onUpdate(new JobUpdate(request.Row.Id, new InstallingPhase(0, "повтор после обрыва связи")));
                await Task.Delay(_networkRetryDelay, ct).ConfigureAwait(false);
            }
        }
    }

    private async Task<string> WaitForDownloadAsync(string jobId, string rowId, Action<JobUpdate> onUpdate, CancellationToken ct)
    {
        while (true)
        {
            ct.ThrowIfCancellationRequested();
            var job = await _engine.DownloadStatusAsync(jobId, ct).ConfigureAwait(false);
            switch (job.Status)
            {
                case "completed":
                    if (string.IsNullOrEmpty(job.OutputPath))
                        throw new EngineException("Движок не вернул путь к скачанному файлу");
                    return job.OutputPath;
                case "error":
                    throw new EngineException(job.Error ?? "ошибка скачивания");
                default:
                    onUpdate(new JobUpdate(rowId, new DownloadingPhase(job.BytesRead ?? 0, job.TotalBytes ?? 0, job.Speed)));
                    await Task.Delay(_pollInterval, ct).ConfigureAwait(false);
                    break;
            }
        }
    }

    private async Task CancelDownloadDetachedAsync(string jobId)
    {
        await Task.Run(async () =>
        {
            try { await _engine.CancelDownloadAsync(jobId, CancellationToken.None).ConfigureAwait(false); }
            catch { }
        }).ConfigureAwait(false);
    }

    private void CleanupDownloads()
    {
        try { _library.CleanDownloads(); } catch { }
    }

    private sealed class ProgressBox
    {
        private readonly object _lock = new();
        private readonly InstallProgressParser _parser = new();

        public (double Progress, string Stage)? Consume(string line)
        {
            lock (_lock) return _parser.Consume(line);
        }
    }
}
