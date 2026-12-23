using System.Text.Json;

namespace IPAInstaller.Core;

public sealed class LibraryStore
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        PropertyNameCaseInsensitive = true,
        WriteIndented = true,
    };

    private readonly SemaphoreSlim _gate = new(1, 1);

    public string Root { get; }
    public string LibraryDirectory => Path.Combine(Root, "Library");
    public string AppsDirectory => Path.Combine(LibraryDirectory, "Apps");
    public string SinfsDirectory => Path.Combine(LibraryDirectory, "Sinfs");
    public string MetadataDirectory => Path.Combine(LibraryDirectory, "Metadata");
    public string IconsDirectory => Path.Combine(LibraryDirectory, "Icons");
    public string DownloadsDirectory => Path.Combine(LibraryDirectory, ".downloads");
    private string IndexPath => Path.Combine(LibraryDirectory, "index.json");

    public LibraryStore(string root)
    {
        Root = root;
    }

    public string IpaPath(LibraryEntry entry) => Path.Combine(AppsDirectory, entry.FileName);

    public IReadOnlyList<string> ExternalSinfPaths(LibraryEntry entry) =>
        entry.SinfFiles.Select(name => Path.Combine(SinfsDirectory, name)).ToList();

    public string? ExternalMetadataPath(LibraryEntry entry) =>
        entry.MetadataFile == null ? null : Path.Combine(MetadataDirectory, entry.MetadataFile);

    public async Task<Dictionary<string, LibraryEntry>> LoadAsync(CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            return LoadCore();
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task RemoveEntryAsync(string bundleId, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            var entries = LoadCore();
            if (!entries.TryGetValue(bundleId, out var entry)) return;
            TryDelete(IpaPath(entry));
            foreach (var sinf in ExternalSinfPaths(entry)) TryDelete(sinf);
            var meta = ExternalMetadataPath(entry);
            if (meta != null) TryDelete(meta);
            if (!string.IsNullOrEmpty(entry.IconFile))
                TryDelete(Path.Combine(IconsDirectory, entry.IconFile));
            entries.Remove(bundleId);
            SaveIndexCore(entries);
        }
        finally
        {
            _gate.Release();
        }
    }

    public void CleanDownloads()
    {
        if (!Directory.Exists(DownloadsDirectory)) return;
        foreach (var item in Directory.EnumerateFileSystemEntries(DownloadsDirectory))
        {
            try
            {
                if (Directory.Exists(item)) Directory.Delete(item, true);
                else File.Delete(item);
            }
            catch { }
        }
    }

    public async Task<string> WriteSinfAsync(byte[] data, string bundleId, string dsid, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            Directory.CreateDirectory(SinfsDirectory);
            var name = $"{bundleId}__{dsid}.sinf";
            await File.WriteAllBytesAsync(Path.Combine(SinfsDirectory, name), data, ct).ConfigureAwait(false);
            return name;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<string> WriteMetadataAsync(byte[] data, string bundleId, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            Directory.CreateDirectory(MetadataDirectory);
            var name = $"{bundleId}.plist";
            await File.WriteAllBytesAsync(Path.Combine(MetadataDirectory, name), data, ct).ConfigureAwait(false);
            return name;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<string> SetIconDataAsync(byte[] data, string bundleId, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            Directory.CreateDirectory(IconsDirectory);
            var name = $"{bundleId}.png";
            await File.WriteAllBytesAsync(Path.Combine(IconsDirectory, name), data, ct).ConfigureAwait(false);
            return name;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<LibraryEntry> ImportIpaAsync(
        string sourcePath, IpaMetadata metadata, long? appId, string? accountId, string? dsid,
        IReadOnlyList<string> sinfFiles, string? metadataFile, byte[]? iconData, string sourceKind,
        CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            Directory.CreateDirectory(AppsDirectory);
            var fileName = $"{metadata.BundleId}.ipa";
            var target = Path.Combine(AppsDirectory, fileName);
            if (!PathsEqual(sourcePath, target))
            {
                if (File.Exists(target)) File.Delete(target);
                File.Copy(sourcePath, target, overwrite: true);
            }
            string? iconFile = null;
            if (iconData != null)
            {
                Directory.CreateDirectory(IconsDirectory);
                iconFile = $"{metadata.BundleId}.png";
                await File.WriteAllBytesAsync(Path.Combine(IconsDirectory, iconFile), iconData, ct).ConfigureAwait(false);
            }
            var info = new FileInfo(target);
            var entry = new LibraryEntry
            {
                BundleId = metadata.BundleId,
                AppId = appId ?? metadata.AppId,
                Name = metadata.Name,
                Version = metadata.Version,
                Build = metadata.Build,
                Executable = metadata.Executable,
                MinimumOS = metadata.MinimumOS,
                FileName = fileName,
                Size = info.Length,
                Mtime = ToUnixSeconds(info.LastWriteTimeUtc),
                IconFile = iconFile,
                AccountId = accountId,
                Dsid = dsid,
                SinfFiles = sinfFiles.ToList(),
                MetadataFile = metadataFile,
                HasEmbeddedSinf = metadata.HasEmbeddedSinf,
                Source = sourceKind,
                AddedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0,
            };
            var entries = LoadCore();
            entries[metadata.BundleId] = entry;
            SaveIndexCore(entries);
            return entry;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<LibraryEntry> AdoptDownloadedIpaAsync(
        string tempPath, IpaMetadata metadata, long? appId, string? accountId, CancellationToken ct = default)
    {
        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            Directory.CreateDirectory(AppsDirectory);
            var fileName = $"{metadata.BundleId}.ipa";
            var target = Path.Combine(AppsDirectory, fileName);
            if (!PathsEqual(tempPath, target))
            {
                if (File.Exists(target)) File.Delete(target);
                File.Move(tempPath, target, overwrite: true);
            }
            var info = new FileInfo(target);
            var iconName = $"{metadata.BundleId}.png";
            var iconFile = File.Exists(Path.Combine(IconsDirectory, iconName)) ? iconName : null;
            var entry = new LibraryEntry
            {
                BundleId = metadata.BundleId,
                AppId = appId ?? metadata.AppId,
                Name = metadata.Name,
                Version = metadata.Version,
                Build = metadata.Build,
                Executable = metadata.Executable,
                MinimumOS = metadata.MinimumOS,
                FileName = fileName,
                Size = info.Length,
                Mtime = ToUnixSeconds(info.LastWriteTimeUtc),
                IconFile = iconFile,
                AccountId = accountId,
                Dsid = null,
                SinfFiles = new List<string>(),
                MetadataFile = null,
                HasEmbeddedSinf = metadata.HasEmbeddedSinf,
                Source = "appstore",
                AddedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0,
            };
            var entries = LoadCore();
            entries[metadata.BundleId] = entry;
            SaveIndexCore(entries);
            return entry;
        }
        finally
        {
            _gate.Release();
        }
    }

    private Dictionary<string, LibraryEntry> LoadCore()
    {
        Directory.CreateDirectory(AppsDirectory);
        var persisted = ReadIndexCore();
        var persistedByFileName = new Dictionary<string, LibraryEntry>(StringComparer.OrdinalIgnoreCase);
        foreach (var entry in persisted.Values)
        {
            persistedByFileName.TryAdd(entry.FileName, entry);
        }

        var files = Directory.EnumerateFiles(AppsDirectory, "*.ipa", SearchOption.TopDirectoryOnly)
            .Select(path => new FileInfo(path))
            .OrderBy(fi => fi.Name, StringComparer.OrdinalIgnoreCase)
            .ToList();

        var result = new Dictionary<string, LibraryEntry>(StringComparer.Ordinal);
        var changed = false;
        foreach (var file in files)
        {
            var fileName = file.Name;
            var size = file.Length;
            var mtime = ToUnixSeconds(file.LastWriteTimeUtc);
            if (persistedByFileName.TryGetValue(fileName, out var old) &&
                old.Size == size && Math.Abs(old.Mtime - mtime) < 0.001 &&
                !result.ContainsKey(old.BundleId) &&
                File.Exists(Path.Combine(AppsDirectory, old.FileName)))
            {
                result[old.BundleId] = old;
                continue;
            }

            IpaMetadata meta;
            try
            {
                meta = IpaMetadataReader.Read(file.FullName);
            }
            catch
            {
                changed = true;
                continue;
            }

            var finalPath = file.FullName;
            var targetName = $"{meta.BundleId}.ipa";
            if (!string.Equals(fileName, targetName, StringComparison.OrdinalIgnoreCase))
            {
                var target = Path.Combine(AppsDirectory, targetName);
                if (File.Exists(target) || result.ContainsKey(meta.BundleId))
                {
                    changed = true;
                    continue;
                }
                try
                {
                    File.Move(file.FullName, target);
                    finalPath = target;
                    changed = true;
                }
                catch
                {
                    changed = true;
                    continue;
                }
            }

            var finalInfo = new FileInfo(finalPath);
            persisted.TryGetValue(meta.BundleId, out var oldEntry);
            if (oldEntry == null) persistedByFileName.TryGetValue(fileName, out oldEntry);
            var iconName = $"{meta.BundleId}.png";
            var iconExists = File.Exists(Path.Combine(IconsDirectory, iconName));
            var entry = new LibraryEntry
            {
                BundleId = meta.BundleId,
                AppId = oldEntry?.AppId ?? meta.AppId,
                Name = meta.Name,
                Version = meta.Version,
                Build = meta.Build,
                Executable = meta.Executable,
                MinimumOS = meta.MinimumOS,
                FileName = targetName,
                Size = finalInfo.Length,
                Mtime = ToUnixSeconds(finalInfo.LastWriteTimeUtc),
                IconFile = iconExists ? iconName : oldEntry?.IconFile,
                AccountId = oldEntry?.AccountId,
                Dsid = oldEntry?.Dsid,
                SinfFiles = oldEntry?.SinfFiles ?? new List<string>(),
                MetadataFile = oldEntry?.MetadataFile,
                HasEmbeddedSinf = meta.HasEmbeddedSinf,
                Source = oldEntry?.Source ?? "scan",
                AddedAt = oldEntry?.AddedAt ?? DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0,
            };
            result[meta.BundleId] = entry;
            changed = true;
        }

        if (result.Count != persisted.Count) changed = true;
        if (changed)
        {
            try { SaveIndexCore(result); } catch { }
        }
        return result;
    }

    private Dictionary<string, LibraryEntry> ReadIndexCore()
    {
        try
        {
            if (!File.Exists(IndexPath)) return new Dictionary<string, LibraryEntry>();
            var json = File.ReadAllText(IndexPath);
            return JsonSerializer.Deserialize<Dictionary<string, LibraryEntry>>(json, JsonOptions)
                   ?? new Dictionary<string, LibraryEntry>();
        }
        catch
        {
            return new Dictionary<string, LibraryEntry>();
        }
    }

    private void SaveIndexCore(Dictionary<string, LibraryEntry> entries)
    {
        Directory.CreateDirectory(LibraryDirectory);
        var json = JsonSerializer.Serialize(entries, JsonOptions);
        var temp = IndexPath + ".tmp";
        File.WriteAllText(temp, json);
        File.Move(temp, IndexPath, overwrite: true);
    }

    private static bool PathsEqual(string a, string b)
    {
        var cmp = OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;
        return string.Equals(Path.GetFullPath(a), Path.GetFullPath(b), cmp);
    }

    private static double ToUnixSeconds(DateTime utc) =>
        new DateTimeOffset(DateTime.SpecifyKind(utc, DateTimeKind.Utc)).ToUnixTimeMilliseconds() / 1000.0;

    private static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }
}
