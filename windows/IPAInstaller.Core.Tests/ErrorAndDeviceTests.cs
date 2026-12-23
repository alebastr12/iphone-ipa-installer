using IPAInstaller.Core;

namespace IPAInstaller.Core.Tests;

public class ErrorAndDeviceTests
{
    [Fact]
    public void ErrorTextMapsConnectionAndNeutralDeviceMessages()
    {
        Assert.True(ErrorText.IsConnectionFailure("Could not connect to lockdownd: Mux error (-8)"));
        Assert.True(ErrorText.IsConnectionFailure("connection reset by peer"));
        Assert.False(ErrorText.IsConnectionFailure("device locked"));

        var messages = new[]
        {
            ErrorText.InstallMessage("verification failed", false),
            ErrorText.InstallMessage("locked", false),
            ErrorText.InstallMessage("Could not connect to lockdownd", true),
            ErrorText.InstallMessage("not found", false),
            ErrorText.InstallMessage("no space", false),
            ErrorText.InstallMessage("trust denied", false),
            ErrorText.InstalledListMessage("not found", false),
        };
        Assert.All(messages, m => Assert.DoesNotContain("iPhone", m));
        Assert.Contains("Wi-Fi", ErrorText.InstallMessage("Could not connect to lockdownd", true));
        Assert.Contains("кабель", ErrorText.InstallMessage("Could not connect to lockdownd", true));
        Assert.Contains("отключено", ErrorText.InstallMessage("Could not connect to lockdownd", false));
        Assert.Contains("Apple ID", ErrorText.InstallMessage("ApplicationVerificationFailed: sinf not found", false));
        Assert.Contains("не найден", ErrorText.InstallMessage("Could not find device (not found)", false));
    }

    [Fact]
    public async Task InstalledAppsUsesNetworkFlagAndParsesXml()
    {
        var xml = """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><array><dict>
<key>CFBundleIdentifier</key><string>com.a.app</string>
<key>CFBundleShortVersionString</key><string>7.33</string>
</dict></array></plist>
""";
        var runner = new StubRunner();
        runner.Results.Enqueue(new ProcessResult(0, xml, ""));
        var svc = new DeviceService(runner, "/tools", () => false);
        var apps = await svc.InstalledAppsAsync("U1", DeviceTransport.Network);
        Assert.Single(apps);
        Assert.Equal("com.a.app", apps[0].BundleId);
        var args = runner.Calls[0].Arguments;
        Assert.Equal(new[] { "-n", "-u", "U1", "--xml", "--user", "-a", "CFBundleIdentifier", "-a", "CFBundleShortVersionString", "-a", "CFBundleDisplayName", "list" }, args);
        Assert.Null(runner.Calls[0].Environment);
    }

    [Fact]
    public async Task InstallBuildsArgumentsWithSinfAndMetadata()
    {
        var runner = new StubRunner();
        runner.Results.Enqueue(new ProcessResult(0, "Install: Complete", ""));
        var svc = new DeviceService(runner, "/tools", () => false);
        var output = await svc.InstallAsync("U1", "/a.ipa", new[] { "/s.sinf" }, "/m.plist", DeviceTransport.Usb);
        Assert.Equal("Install: Complete", output);
        Assert.Equal(new[] { "-u", "U1", "-s", "/s.sinf", "-m", "/m.plist", "install", "/a.ipa" }, runner.Calls[0].Arguments);
    }

    [Fact]
    public async Task NetworkInstallFailureMapsToWifiHint()
    {
        var runner = new StubRunner();
        runner.Results.Enqueue(new ProcessResult(1, "", "Could not connect to lockdownd: Mux error (-8)"));
        var svc = new DeviceService(runner, "/tools", () => false);
        var error = await Assert.ThrowsAsync<DeviceInstallException>(() =>
            svc.InstallAsync("U1", "/a.ipa", Array.Empty<string>(), null, DeviceTransport.Network));
        Assert.Contains("Wi-Fi", error.Message);
        Assert.Contains("кабель", error.Message);
        Assert.Contains("Mux error", error.Log);
    }

    [Fact]
    public void ToolEnvironmentPointsToNetmuxdOnlyWhenListening()
    {
        var env = DeviceService.ToolEnvironment(true);
        Assert.Equal("127.0.0.1:27016", env["USBMUXD_SOCKET_ADDRESS"]);
        Assert.Empty(DeviceService.ToolEnvironment(false));
    }

    [Fact]
    public void ProgressParserParsesStagesAndComplete()
    {
        var parser = new InstallProgressParser();
        var progress = parser.Consume("Install: InstallingApplication (60%)");
        Assert.NotNull(progress);
        Assert.Equal(0.6, progress!.Value.Progress, 3);
        Assert.Equal("InstallingApplication", progress.Value.Stage);
        var complete = parser.Consume("Install: Complete");
        Assert.NotNull(complete);
        Assert.Equal(1.0, complete!.Value.Progress);
        Assert.True(parser.SawComplete);
        Assert.Null(parser.Consume("Install: something else"));
    }
}
