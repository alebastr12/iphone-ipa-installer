using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace IPAInstaller.Core;

public sealed record UpdateInfo(
    string Version,
    string ReleaseUrl,
    string InstallerUrl = "",
    string InstallerChecksumUrl = "",
    string AssetName = "");

public sealed class UpdateException : Exception
{
    public UpdateException(string message) : base(message) { }
}

public sealed class UpdateService
{
    public const string LatestReleaseUrl = "https://github.com/alebastr12/iphone-ipa-installer/releases/latest";
    public const string ReleaseDownloadBase = "https://github.com/alebastr12/iphone-ipa-installer/releases/download";
    private static readonly Regex TagRegex = new(@"/releases/tag/v?([^/?#]+)", RegexOptions.Compiled | RegexOptions.IgnoreCase);
    private static readonly Regex Sha256Regex = new(@"\b[0-9a-fA-F]{64}\b", RegexOptions.Compiled);

    private readonly HttpClient _http;

    public UpdateService(HttpClient? http = null)
    {
        if (http != null)
        {
            _http = http;
        }
        else
        {
            var handler = new HttpClientHandler { AllowAutoRedirect = false };
            _http = new HttpClient(handler) { Timeout = Timeout.InfiniteTimeSpan };
        }
    }

    public static string? ParseTagFromLocation(string? location)
    {
        if (string.IsNullOrWhiteSpace(location)) return null;
        var match = TagRegex.Match(location);
        return match.Success ? match.Groups[1].Value : null;
    }

    public static string? ExtractSha256(string? checksumText)
    {
        if (string.IsNullOrWhiteSpace(checksumText)) return null;
        var match = Sha256Regex.Match(checksumText);
        return match.Success ? match.Value.ToLowerInvariant() : null;
    }

    public static string InstallerAssetName(string version) => $"IPAInstaller-Setup-{version}-win-x64.exe";

    public async Task<UpdateInfo?> CheckAsync(string currentVersion, CancellationToken ct = default)
    {
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromSeconds(15));
            using var request = new HttpRequestMessage(HttpMethod.Get, LatestReleaseUrl);
            request.Headers.UserAgent.ParseAdd($"IPAInstaller/{currentVersion}");
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token).ConfigureAwait(false);
            string? location = null;
            if (response.Headers.Location != null)
                location = response.Headers.Location.ToString();
            else if (response.RequestMessage?.RequestUri != null)
                location = response.RequestMessage.RequestUri.ToString();
            var tag = ParseTagFromLocation(location);
            if (string.IsNullOrEmpty(tag)) return null;
            var normalized = tag.TrimStart('v', 'V');
            if (VersionComparer.Compare(currentVersion, normalized) >= 0) return null;
            var releaseUrl = $"https://github.com/alebastr12/iphone-ipa-installer/releases/tag/v{normalized}";
            var assetName = InstallerAssetName(normalized);
            var installerUrl = $"{ReleaseDownloadBase}/v{normalized}/{assetName}";
            return new UpdateInfo(normalized, releaseUrl, installerUrl, installerUrl + ".sha256", assetName);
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

    /// Скачивает установщик обновления, сверяет SHA-256 с файлом .sha256 из релиза
    /// и возвращает путь к готовому к запуску установщику.
    public async Task<string> DownloadInstallerAsync(UpdateInfo update, string updatesDirectory,
        IProgress<double>? progress = null, CancellationToken ct = default)
    {
        if (string.IsNullOrEmpty(update.InstallerUrl) || string.IsNullOrEmpty(update.InstallerChecksumUrl) ||
            string.IsNullOrEmpty(update.AssetName))
            throw new UpdateException("В релизе нет ссылки на установщик обновления");

        Directory.CreateDirectory(updatesDirectory);
        string expected;
        try
        {
            using var checksumCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            checksumCts.CancelAfter(TimeSpan.FromSeconds(30));
            using var checksumRequest = new HttpRequestMessage(HttpMethod.Get, update.InstallerChecksumUrl);
            checksumRequest.Headers.UserAgent.ParseAdd("IPAInstaller/updater");
            using var checksumResponse = await _http.SendAsync(checksumRequest, HttpCompletionOption.ResponseContentRead, checksumCts.Token).ConfigureAwait(false);
            if (!checksumResponse.IsSuccessStatusCode)
                throw new UpdateException($"Не удалось получить контрольную сумму обновления (HTTP {(int)checksumResponse.StatusCode})");
            var checksumText = await checksumResponse.Content.ReadAsStringAsync(checksumCts.Token).ConfigureAwait(false);
            expected = ExtractSha256(checksumText)
                       ?? throw new UpdateException("Не удалось проверить контрольную сумму обновления");
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (UpdateException)
        {
            throw;
        }
        catch (Exception ex)
        {
            throw new UpdateException($"Не удалось получить контрольную сумму обновления: {ex.Message}");
        }

        var finalPath = Path.Combine(updatesDirectory, update.AssetName);
        var tempPath = finalPath + ".download";
        TryDelete(tempPath);
        try
        {
            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(TimeSpan.FromMinutes(15));
            using var request = new HttpRequestMessage(HttpMethod.Get, update.InstallerUrl);
            request.Headers.UserAgent.ParseAdd("IPAInstaller/updater");
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
                throw new UpdateException($"Не удалось скачать обновление (HTTP {(int)response.StatusCode})");
            var total = response.Content.Headers.ContentLength;
            await using var input = await response.Content.ReadAsStreamAsync(cts.Token).ConfigureAwait(false);
            await using var output = new FileStream(tempPath, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true);
            using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            var buffer = new byte[81920];
            long readTotal = 0;
            var lastPercent = -1;
            int read;
            while ((read = await input.ReadAsync(buffer.AsMemory(0, buffer.Length), cts.Token).ConfigureAwait(false)) > 0)
            {
                await output.WriteAsync(buffer.AsMemory(0, read), cts.Token).ConfigureAwait(false);
                hasher.AppendData(buffer, 0, read);
                readTotal += read;
                if (total is long length && length > 0)
                {
                    var percent = (int)Math.Min(100, readTotal * 100 / length);
                    if (percent != lastPercent)
                    {
                        lastPercent = percent;
                        progress?.Report(Math.Min(1.0, (double)readTotal / length));
                    }
                }
            }
            progress?.Report(1.0);
            var actual = Convert.ToHexString(hasher.GetHashAndReset()).ToLowerInvariant();
            if (!string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase))
                throw new UpdateException("Контрольная сумма обновления не совпадает");
            output.Close();
            File.Move(tempPath, finalPath, overwrite: true);
            return finalPath;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            TryDelete(tempPath);
            throw;
        }
        catch (OperationCanceledException)
        {
            TryDelete(tempPath);
            throw new UpdateException("Загрузка обновления заняла слишком много времени");
        }
        catch (UpdateException)
        {
            TryDelete(tempPath);
            throw;
        }
        catch (Exception ex)
        {
            TryDelete(tempPath);
            throw new UpdateException($"Не удалось скачать обновление: {ex.Message}");
        }
    }

    private static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }
}

public static class IconLoader
{
    public static string? ArtworkUrlFromLookupJson(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (!doc.RootElement.TryGetProperty("results", out var results) || results.ValueKind != JsonValueKind.Array)
                return null;
            foreach (var item in results.EnumerateArray())
            {
                if (item.TryGetProperty("artworkUrl512", out var large) && large.ValueKind == JsonValueKind.String &&
                    !string.IsNullOrWhiteSpace(large.GetString()))
                    return large.GetString();
                if (item.TryGetProperty("artworkUrl100", out var small) && small.ValueKind == JsonValueKind.String &&
                    !string.IsNullOrWhiteSpace(small.GetString()))
                    return small.GetString();
            }
            return null;
        }
        catch
        {
            return null;
        }
    }

    public static async Task<string?> FetchAsync(string bundleId, string iconsDirectory, HttpClient? http = null, CancellationToken ct = default)
    {
        if (string.IsNullOrEmpty(bundleId)) return null;
        var cachePath = Path.Combine(iconsDirectory, $"{bundleId}.png");
        if (File.Exists(cachePath)) return cachePath;
        var client = http ?? SharedHttp;
        try
        {
            var lookup = $"https://itunes.apple.com/lookup?bundleId={Uri.EscapeDataString(bundleId)}";
            var json = await client.GetStringAsync(lookup, ct).ConfigureAwait(false);
            var artwork = ArtworkUrlFromLookupJson(json);
            if (string.IsNullOrEmpty(artwork)) return null;
            var bytes = await client.GetByteArrayAsync(artwork, ct).ConfigureAwait(false);
            if (bytes.Length == 0) return null;
            Directory.CreateDirectory(iconsDirectory);
            await File.WriteAllBytesAsync(cachePath, bytes, ct).ConfigureAwait(false);
            return cachePath;
        }
        catch
        {
            return null;
        }
    }

    private static readonly HttpClient SharedHttp = new() { Timeout = TimeSpan.FromSeconds(15) };
}
