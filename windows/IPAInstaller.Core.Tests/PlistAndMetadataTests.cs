using IPAInstaller.Core;

namespace IPAInstaller.Core.Tests;

public class PlistAndMetadataTests
{
    [Fact]
    public void BinaryPlistParsesStringsAndIntegers()
    {
        var bytes = Convert.FromBase64String(TestFixtures.BinaryInfoPlistBase64);
        var dict = Assert.IsType<Dictionary<string, object?>>(PlistReader.Parse(bytes));
        Assert.Equal("ru.example.binary", dict["CFBundleIdentifier"]);
        Assert.Equal("2.3.4", dict["CFBundleShortVersionString"]);
        Assert.Equal("Binary App", dict["CFBundleDisplayName"]);
        Assert.Equal("BinApp", dict["CFBundleExecutable"]);
        Assert.Equal("15.0", dict["MinimumOSVersion"]);
    }

    [Fact]
    public void BinaryPlistParsesIpaMetadata()
    {
        using var temp = new TempDir();
        var ipa = TestFixtures.MakeIpa(Path.Combine(temp.Path, "bin.ipa"), binaryInfo: true);
        var meta = IpaMetadataReader.Read(ipa);
        Assert.Equal("ru.example.binary", meta.BundleId);
        Assert.Equal("Binary App", meta.Name);
        Assert.Equal("2.3.4", meta.Version);
        Assert.Equal("234", meta.Build);
        Assert.Equal("BinApp", meta.Executable);
        Assert.Equal("15.0", meta.MinimumOS);
    }

    [Fact]
    public void XmlIpaMetadataReadsItemIdAndSinf()
    {
        using var temp = new TempDir();
        var ipa = TestFixtures.MakeIpa(Path.Combine(temp.Path, "app.ipa"), "ru.example.app", "Example", "1.2.3", "123", "Example", itemId: 417281773);
        var meta = IpaMetadataReader.Read(ipa);
        Assert.Equal("ru.example.app", meta.BundleId);
        Assert.Equal("Example", meta.Name);
        Assert.Equal("1.2.3", meta.Version);
        Assert.Equal(417281773, meta.AppId);
        Assert.True(meta.HasEmbeddedSinf);
    }

    [Fact]
    public void IpaWithoutEmbeddedSinfReportsFalse()
    {
        using var temp = new TempDir();
        var ipa = TestFixtures.MakeIpa(Path.Combine(temp.Path, "nosinf.ipa"), embeddedSinf: false);
        var meta = IpaMetadataReader.Read(ipa);
        Assert.False(meta.HasEmbeddedSinf);
    }

    [Fact]
    public void InvalidFilesThrowTypedErrors()
    {
        using var temp = new TempDir();
        var missing = Path.Combine(temp.Path, "missing.ipa");
        var error = Assert.Throws<IpaMetadataException>(() => IpaMetadataReader.Read(missing));
        Assert.Equal(IpaMetadataError.UnzipFailed, error.Error);

        var notIpa = Path.Combine(temp.Path, "notipa.zip");
        using (var zip = System.IO.Compression.ZipFile.Open(notIpa, System.IO.Compression.ZipArchiveMode.Create))
        {
            zip.CreateEntry("hello.txt");
        }
        var notIpaError = Assert.Throws<IpaMetadataException>(() => IpaMetadataReader.Read(notIpa));
        Assert.Equal(IpaMetadataError.NotAnIpa, notIpaError.Error);
    }

    [Fact]
    public void InstalledAppsParserHandlesXmlArrayAndDict()
    {
        var xml = """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><array>
<dict>
<key>CFBundleIdentifier</key><string>com.a.app</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleDisplayName</key><string>App A</string>
</dict>
<dict>
<key>CFBundleIdentifier</key><string>com.b.app</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
</dict>
</array></plist>
""";
        var list = InstalledAppsParser.ParseXml(xml);
        Assert.Equal(2, list.Count);
        Assert.Equal("com.a.app", list[0].BundleId);
        Assert.Equal("1.0", list[0].Version);
        Assert.Equal("App A", list[0].DisplayName);
        Assert.Equal("com.b.app", list[1].BundleId);

        var dictXml = """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>com.c.app</key><dict><key>CFBundleShortVersionString</key><string>3.0</string></dict>
</dict></plist>
""";
        var dictList = InstalledAppsParser.ParseXml(dictXml);
        Assert.Single(dictList);
        Assert.Equal("com.c.app", dictList[0].BundleId);
        Assert.Equal("3.0", dictList[0].Version);
    }

    [Fact]
    public void InstalledAppsParserHandlesJsonArray()
    {
        var json = """[{"CFBundleIdentifier":"com.a.app","CFBundleShortVersionString":"1.2","CFBundleDisplayName":"A"}]""";
        var list = InstalledAppsParser.ParseJson(json);
        Assert.Single(list);
        Assert.Equal("com.a.app", list[0].BundleId);
        Assert.Equal("1.2", list[0].Version);
    }
}
