using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.Json;

namespace IPAInstaller.Core;

public sealed record IpaMetadata(
    string BundleId,
    string Name,
    string Version,
    string Build,
    string Executable,
    string? MinimumOS,
    long? AppId,
    bool HasEmbeddedSinf);

public enum IpaMetadataError
{
    NotAnIpa,
    InvalidInfoPlist,
    UnzipFailed,
}

public sealed class IpaMetadataException : Exception
{
    public IpaMetadataError Error { get; }

    public IpaMetadataException(IpaMetadataError error, string? message = null)
        : base(message ?? error.ToString())
    {
        Error = error;
    }
}

public static class IpaMetadataReader
{
    public static IpaMetadata Read(string ipaPath)
    {
        ZipArchive archive;
        try
        {
            archive = ZipFile.OpenRead(ipaPath);
        }
        catch (Exception)
        {
            throw new IpaMetadataException(IpaMetadataError.UnzipFailed);
        }

        using (archive)
        {
            ZipArchiveEntry? infoEntry = null;
            foreach (var entry in archive.Entries)
            {
                if (IsTopLevelInfoPlist(entry.FullName))
                {
                    infoEntry = entry;
                    break;
                }
            }
            if (infoEntry == null) throw new IpaMetadataException(IpaMetadataError.NotAnIpa);

            var appDir = infoEntry.FullName[..^"/Info.plist".Length];
            var infoData = ReadEntry(infoEntry);
            Dictionary<string, object?> info;
            try
            {
                info = PlistReader.Parse(infoData) as Dictionary<string, object?>
                       ?? throw new FormatException("Info.plist не является словарём");
            }
            catch (Exception)
            {
                throw new IpaMetadataException(IpaMetadataError.InvalidInfoPlist);
            }

            var bundleId = NonEmpty(GetString(info, "CFBundleIdentifier"));
            var executable = NonEmpty(GetString(info, "CFBundleExecutable"));
            if (bundleId == null || executable == null)
                throw new IpaMetadataException(IpaMetadataError.InvalidInfoPlist);

            var name = NonEmpty(GetString(info, "CFBundleDisplayName"))
                       ?? NonEmpty(GetString(info, "CFBundleName"))
                       ?? bundleId;
            var version = GetString(info, "CFBundleShortVersionString") ?? "0";
            var build = GetString(info, "CFBundleVersion") ?? "0";
            var minimumOS = GetString(info, "MinimumOSVersion");
            var hasEmbeddedSinf = archive.Entries.Any(e => e.FullName == $"{appDir}/SC_Info/{executable}.sinf");

            long? appId = null;
            var metaEntry = archive.Entries.FirstOrDefault(e => e.FullName == "iTunesMetadata.plist");
            if (metaEntry != null)
            {
                try
                {
                    if (PlistReader.Parse(ReadEntry(metaEntry)) is Dictionary<string, object?> meta)
                    {
                        appId = ToLong(meta.TryGetValue("itemId", out var itemId) ? itemId : null);
                    }
                }
                catch
                {
                    // iTunesMetadata.plist необязателен
                }
            }

            return new IpaMetadata(bundleId, name, version, build, executable, minimumOS, appId, hasEmbeddedSinf);
        }
    }

    private static bool IsTopLevelInfoPlist(string entry)
    {
        var parts = entry.Split('/');
        return parts.Length == 3 && parts[0] == "Payload" && parts[1].EndsWith(".app", StringComparison.Ordinal) && parts[2] == "Info.plist";
    }

    private static byte[] ReadEntry(ZipArchiveEntry entry)
    {
        using var stream = entry.Open();
        using var memory = new MemoryStream();
        stream.CopyTo(memory);
        return memory.ToArray();
    }

    internal static string? GetString(Dictionary<string, object?> dict, string key)
    {
        if (!dict.TryGetValue(key, out var value) || value == null) return null;
        return value as string ?? Convert.ToString(value, CultureInfo.InvariantCulture);
    }

    internal static long? ToLong(object? value)
    {
        return value switch
        {
            long l => l,
            int i => i,
            double d => (long)d,
            float f => (long)f,
            string s when long.TryParse(s.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed) => parsed,
            _ => null,
        };
    }

    private static string? NonEmpty(string? value) => string.IsNullOrEmpty(value) ? null : value;
}

/// <summary>
/// Разбор вывода `ideviceinstaller ... list --user --xml` (plist-массив словарей)
/// и на всякий случай JSON-массива.
/// </summary>
public static class InstalledAppsParser
{
    public static List<InstalledApp> ParseXml(string xml)
    {
        var root = PlistReader.ParseXml(xml);
        return ParseRoot(root);
    }

    public static List<InstalledApp> ParseJson(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var root = doc.RootElement;
        var result = new List<InstalledApp>();
        if (root.ValueKind == JsonValueKind.Array)
        {
            foreach (var element in root.EnumerateArray())
            {
                if (element.ValueKind != JsonValueKind.Object) continue;
                var app = FromJsonObject(element);
                if (app != null) result.Add(app);
            }
        }
        else if (root.ValueKind == JsonValueKind.Object)
        {
            var single = FromJsonObject(root);
            if (single != null)
            {
                result.Add(single);
            }
            else
            {
                foreach (var property in root.EnumerateObject())
                {
                    if (property.Value.ValueKind != JsonValueKind.Object) continue;
                    var app = FromJsonObject(property.Value, property.Name);
                    if (app != null) result.Add(app);
                }
            }
        }
        return result;
    }

    private static List<InstalledApp> ParseRoot(object? root)
    {
        var result = new List<InstalledApp>();
        if (root is List<object?> list)
        {
            foreach (var item in list)
            {
                if (item is Dictionary<string, object?> dict)
                {
                    var app = FromPlistDict(dict);
                    if (app != null) result.Add(app);
                }
            }
        }
        else if (root is Dictionary<string, object?> top)
        {
            if (top.ContainsKey("CFBundleIdentifier") || top.ContainsKey("CFBundleShortVersionString"))
            {
                var single = FromPlistDict(top);
                if (single != null) result.Add(single);
            }
            else
            {
                foreach (var pair in top)
                {
                    if (pair.Value is Dictionary<string, object?> dict)
                    {
                        var app = FromPlistDict(dict, pair.Key);
                        if (app != null) result.Add(app);
                    }
                }
            }
        }
        return result;
    }

    private static InstalledApp? FromPlistDict(Dictionary<string, object?> dict, string? fallbackBundleId = null)
    {
        var bundleId = NonEmpty(IpaMetadataReader.GetString(dict, "CFBundleIdentifier")) ?? NonEmpty(fallbackBundleId);
        var version = NonEmpty(IpaMetadataReader.GetString(dict, "CFBundleShortVersionString"));
        if (bundleId == null || version == null) return null;
        return new InstalledApp
        {
            BundleId = bundleId,
            Version = version,
            DisplayName = NonEmpty(IpaMetadataReader.GetString(dict, "CFBundleDisplayName")),
        };
    }

    private static InstalledApp? FromJsonObject(JsonElement element, string? fallbackBundleId = null)
    {
        string? Get(string key)
        {
            if (!element.TryGetProperty(key, out var value)) return null;
            if (value.ValueKind == JsonValueKind.String) return value.GetString();
            return null;
        }
        var bundleId = NonEmpty(Get("CFBundleIdentifier")) ?? NonEmpty(fallbackBundleId);
        var version = NonEmpty(Get("CFBundleShortVersionString"));
        if (bundleId == null || version == null) return null;
        return new InstalledApp
        {
            BundleId = bundleId,
            Version = version,
            DisplayName = NonEmpty(Get("CFBundleDisplayName")),
        };
    }

    private static string? NonEmpty(string? value) => string.IsNullOrEmpty(value) ? null : value;
}
