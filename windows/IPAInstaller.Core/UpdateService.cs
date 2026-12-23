using System.Text.Json;
using System.Text.RegularExpressions;

namespace IPAInstaller.Core;

public sealed record UpdateInfo(string Version, string ReleaseUrl);

public sealed class UpdateService
{
    public const string LatestReleaseUrl = "https://github.com/alebastr12/iphone-ipa-installer/releases/latest";
    private static readonly Regex TagRegex = new(@"/releases/tag/v?([^/?#]+)", RegexOptions.Compiled | RegexOptions.IgnoreCase);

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
            _http = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(15) };
        }
    }

    public static string? ParseTagFromLocation(string? location)
    {
        if (string.IsNullOrWhiteSpace(location)) return null;
        var match = TagRegex.Match(location);
        return match.Success ? match.Groups[1].Value : null;
    }

    public async Task<UpdateInfo?> CheckAsync(string currentVersion, CancellationToken ct = default)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, LatestReleaseUrl);
            request.Headers.UserAgent.ParseAdd($"IPAInstaller/{currentVersion}");
            using var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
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
            return new UpdateInfo(normalized, releaseUrl);
        }
        catch
        {
            return null;
        }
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
