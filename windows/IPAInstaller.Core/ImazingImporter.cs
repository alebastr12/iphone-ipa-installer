namespace IPAInstaller.Core;

public sealed record ImportResult(int Imported, int Failed);

public static class ImazingImporter
{
    public static async Task<ImportResult> ImportFolderAsync(string imazingLibrary, LibraryStore store, CancellationToken ct = default)
    {
        var appsDir = Path.Combine(imazingLibrary, "Apps");
        if (!Directory.Exists(appsDir)) return new ImportResult(0, 0);

        var appsInfo = new Dictionary<string, Dictionary<string, object?>>(StringComparer.Ordinal);
        var appsPlist = Path.Combine(imazingLibrary, "Apps.plist");
        if (File.Exists(appsPlist))
        {
            try
            {
                if (PlistReader.Parse(File.ReadAllBytes(appsPlist)) is Dictionary<string, object?> root)
                {
                    foreach (var pair in root)
                    {
                        if (pair.Value is Dictionary<string, object?> info)
                            appsInfo[pair.Key] = info;
                    }
                }
            }
            catch { }
        }
        var knownBundleIds = appsInfo.Keys.OrderByDescending(k => k.Length).ToList();

        var ipaFiles = Directory.EnumerateFiles(appsDir, "*.ipa", SearchOption.TopDirectoryOnly)
            .OrderBy(p => Path.GetFileName(p), StringComparer.OrdinalIgnoreCase)
            .ToList();
        var iconsDir = Path.Combine(appsDir, "Icons");
        var iconFiles = Directory.Exists(iconsDir)
            ? Directory.EnumerateFiles(iconsDir).Select(Path.GetFileName).Where(n => n != null).Select(n => n!).ToList()
            : new List<string>();

        var imported = 0;
        var failed = 0;
        foreach (var file in ipaFiles)
        {
            ct.ThrowIfCancellationRequested();
            try
            {
                var fileName = Path.GetFileName(file);
                string? nameBundleId = null;
                string? nameBuild = null;
                foreach (var known in knownBundleIds)
                {
                    var prefix = known + "-";
                    if (fileName.StartsWith(prefix, StringComparison.Ordinal) &&
                        fileName.EndsWith(".ipa", StringComparison.OrdinalIgnoreCase))
                    {
                        nameBundleId = known;
                        nameBuild = fileName[prefix.Length..^".ipa".Length];
                        break;
                    }
                }

                var metadata = IpaMetadataReader.Read(file);
                var bundleId = nameBundleId ?? metadata.BundleId;
                appsInfo.TryGetValue(bundleId, out var info);
                long? appId = info != null && info.TryGetValue("storeID", out var storeId) ? IpaMetadataReader.ToLong(storeId) : null;

                Dictionary<string, object?>? versionEntry = null;
                if (info != null && info.TryGetValue("Versions", out var rawVersions) && rawVersions is Dictionary<string, object?> versions)
                {
                    if (nameBuild != null && versions.TryGetValue(nameBuild, out var exact) && exact is Dictionary<string, object?> exactDict)
                    {
                        versionEntry = exactDict;
                    }
                    else
                    {
                        versionEntry = versions.Values
                            .OfType<Dictionary<string, object?>>()
                            .FirstOrDefault(v => v.TryGetValue("bundleShortVersion", out var bsv) && bsv as string == metadata.Version);
                    }
                }

                var sinfFiles = new List<string>();
                string? firstDsid = null;
                if (versionEntry != null && versionEntry.TryGetValue("SINFs", out var rawSinfs) && rawSinfs is Dictionary<string, object?> sinfs)
                {
                    foreach (var dsid in sinfs.Keys.OrderBy(k => k, StringComparer.Ordinal))
                    {
                        if (sinfs[dsid] is byte[] data)
                        {
                            var name = await store.WriteSinfAsync(data, bundleId, dsid, ct).ConfigureAwait(false);
                            sinfFiles.Add(name);
                            firstDsid ??= dsid;
                        }
                    }
                }

                string? metadataFile = null;
                if (versionEntry != null && versionEntry.TryGetValue("iTunesMetadata", out var rawMeta) && rawMeta is byte[] metaData)
                    metadataFile = await store.WriteMetadataAsync(metaData, bundleId, ct).ConfigureAwait(false);

                byte[]? iconData = null;
                var exactIcon = iconFiles.FirstOrDefault(f => f == $"{bundleId}-{nameBuild ?? ""}.png");
                if (exactIcon != null)
                    iconData = await File.ReadAllBytesAsync(Path.Combine(iconsDir, exactIcon), ct).ConfigureAwait(false);
                else
                {
                    var anyIcon = iconFiles
                        .Where(f => f.StartsWith(bundleId + "-", StringComparison.Ordinal) && f.EndsWith(".png", StringComparison.OrdinalIgnoreCase))
                        .OrderBy(f => f, StringComparer.Ordinal)
                        .LastOrDefault();
                    if (anyIcon != null)
                        iconData = await File.ReadAllBytesAsync(Path.Combine(iconsDir, anyIcon), ct).ConfigureAwait(false);
                }

                var target = Path.Combine(store.AppsDirectory, $"{bundleId}.ipa");
                if (File.Exists(target) && File.GetLastWriteTimeUtc(target) >= File.GetLastWriteTimeUtc(file))
                    continue;

                await store.ImportIpaAsync(file, metadata, appId, null, firstDsid, sinfFiles, metadataFile,
                    iconData, "imazing", ct).ConfigureAwait(false);
                imported++;
            }
            catch (OperationCanceledException)
            {
                throw;
            }
            catch
            {
                failed++;
            }
        }
        return new ImportResult(imported, failed);
    }
}
