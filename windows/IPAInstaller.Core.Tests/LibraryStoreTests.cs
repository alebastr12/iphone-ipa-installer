using IPAInstaller.Core;

namespace IPAInstaller.Core.Tests;

public class LibraryStoreTests
{
    [Fact]
    public async Task ImportLoadAndRemoveEntry()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var source = TestFixtures.MakeIpa(Path.Combine(temp.Path, "src.ipa"), "ru.example.app", "Example", "1.2.3", "123", itemId: 111);
        var meta = IpaMetadataReader.Read(source);
        var sinfName = await store.WriteSinfAsync(new byte[] { 1, 2, 3 }, meta.BundleId, "dsid1");
        var metaName = await store.WriteMetadataAsync(new byte[] { 4, 5 }, meta.BundleId);
        var iconName = await store.SetIconDataAsync(new byte[] { 6 }, meta.BundleId);
        var entry = await store.ImportIpaAsync(source, meta, 111, "acc1", "dsid1",
            new[] { sinfName }, metaName, new byte[] { 6 }, "imazing");

        Assert.Equal("ru.example.app", entry.BundleId);
        Assert.Equal(111, entry.AppId);
        Assert.True(entry.Size > 0);
        Assert.True(File.Exists(store.IpaPath(entry)));

        var loaded = await store.LoadAsync();
        Assert.True(loaded.ContainsKey("ru.example.app"));
        Assert.Equal("1.2.3", loaded["ru.example.app"].Version);
        Assert.Equal("acc1", loaded["ru.example.app"].AccountId);
        Assert.True(File.Exists(Path.Combine(store.IconsDirectory, iconName)));

        await store.RemoveEntryAsync("ru.example.app");
        Assert.False(File.Exists(store.IpaPath(entry)));
        Assert.False(File.Exists(Path.Combine(store.SinfsDirectory, sinfName)));
        Assert.False(File.Exists(Path.Combine(store.MetadataDirectory, metaName)));
        Assert.Empty(await store.LoadAsync());
    }

    [Fact]
    public async Task AdoptDownloadedIpaMovesFileIntoLibrary()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        Directory.CreateDirectory(store.DownloadsDirectory);
        var downloaded = TestFixtures.MakeIpa(Path.Combine(store.DownloadsDirectory, "download.ipa"), "ru.example.dl", "Downloaded", "2.0", "200");
        var meta = IpaMetadataReader.Read(downloaded);
        var entry = await store.AdoptDownloadedIpaAsync(downloaded, meta, 222, "acc");
        Assert.Equal("appstore", entry.Source);
        Assert.False(File.Exists(downloaded));
        Assert.True(File.Exists(store.IpaPath(entry)));
        var loaded = await store.LoadAsync();
        Assert.Equal("2.0", loaded["ru.example.dl"].Version);
    }

    [Fact]
    public async Task LoadRenamesFilesAndSkipsCorruptArchives()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        Directory.CreateDirectory(store.AppsDirectory);
        TestFixtures.MakeIpa(Path.Combine(store.AppsDirectory, "arbitrary-name.ipa"), "ru.example.rename", "Renamed", "1.0");
        await File.WriteAllTextAsync(Path.Combine(store.AppsDirectory, "broken.ipa"), "not a zip");
        var entries = await store.LoadAsync();
        Assert.Single(entries);
        Assert.True(entries.ContainsKey("ru.example.rename"));
        Assert.True(File.Exists(Path.Combine(store.AppsDirectory, "ru.example.rename.ipa")));
    }

    [Fact]
    public void CleanDownloadsRemovesLeftovers()
    {
        using var temp = new TempDir();
        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        Directory.CreateDirectory(store.DownloadsDirectory);
        File.WriteAllText(Path.Combine(store.DownloadsDirectory, "part.ipa.tmp"), "x");
        store.CleanDownloads();
        Assert.Empty(Directory.EnumerateFileSystemEntries(store.DownloadsDirectory));
    }

    [Fact]
    public async Task ImazingImporterReadsAppsPlistSinfsAndIcons()
    {
        using var temp = new TempDir();
        var libraryRoot = Path.Combine(temp.Path, "iMazing", "Library");
        var appsDir = Path.Combine(libraryRoot, "Apps");
        var iconsDir = Path.Combine(appsDir, "Icons");
        Directory.CreateDirectory(iconsDir);
        TestFixtures.MakeIpa(Path.Combine(appsDir, "ru.example.imazing-100.ipa"), "ru.example.imazing", "iMazing App", "3.0", "100", embeddedSinf: false);
        await File.WriteAllBytesAsync(Path.Combine(iconsDir, "ru.example.imazing-100.png"), new byte[] { 9, 8, 7 });
        var appsPlist = """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>ru.example.imazing</key>
  <dict>
    <key>storeID</key><integer>555</integer>
    <key>Versions</key>
    <dict>
      <key>100</key>
      <dict>
        <key>bundleShortVersion</key><string>3.0</string>
        <key>SINFs</key>
        <dict><key>dsid42</key><data>AQID</data></dict>
        <key>iTunesMetadata</key><data>BAUG</data>
      </dict>
    </dict>
  </dict>
</dict></plist>
""";
        await File.WriteAllTextAsync(Path.Combine(libraryRoot, "Apps.plist"), appsPlist);

        var store = new LibraryStore(Path.Combine(temp.Path, "root"));
        var result = await ImazingImporter.ImportFolderAsync(libraryRoot, store);
        Assert.Equal(1, result.Imported);
        Assert.Equal(0, result.Failed);
        var entries = await store.LoadAsync();
        var entry = entries["ru.example.imazing"];
        Assert.Equal(555, entry.AppId);
        Assert.Equal("dsid42", entry.Dsid);
        Assert.Single(entry.SinfFiles);
        Assert.Equal("ru.example.imazing.plist", entry.MetadataFile);
        Assert.False(entry.HasEmbeddedSinf);
        Assert.Equal(new byte[] { 9, 8, 7 }, await File.ReadAllBytesAsync(Path.Combine(store.IconsDirectory, entry.IconFile!)));
        Assert.Equal(new byte[] { 1, 2, 3 }, await File.ReadAllBytesAsync(store.ExternalSinfPaths(entry)[0]));
    }
}
