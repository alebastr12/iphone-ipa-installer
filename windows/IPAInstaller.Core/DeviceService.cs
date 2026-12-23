using System.Net;
using System.Net.Sockets;
using System.Text;

namespace IPAInstaller.Core;

public sealed class DeviceInstallException : Exception
{
    public string Log { get; }

    public DeviceInstallException(string message, string log) : base(message)
    {
        Log = log;
    }
}

public sealed class DeviceListException : Exception
{
    public DeviceListException(string message) : base(message) { }
}

public interface IDeviceService
{
    Task<List<InstalledApp>> InstalledAppsAsync(string udid, DeviceTransport transport, CancellationToken ct = default);
    Task<string> InstallAsync(string udid, string ipaPath, IReadOnlyList<string> sinfPaths, string? metadataPath,
        DeviceTransport transport, Action<string>? onLine = null, CancellationToken ct = default);
}

public sealed class DeviceService : IDeviceService
{
    private readonly IProcessRunner _runner;
    private readonly string _toolsDirectory;
    private readonly Func<bool> _netmuxdProbe;

    public DeviceService(IProcessRunner runner, string toolsDirectory, Func<bool>? netmuxdProbe = null)
    {
        _runner = runner;
        _toolsDirectory = toolsDirectory;
        _netmuxdProbe = netmuxdProbe ?? (() => ProbeNetmuxd());
    }

    public string InstallerPath =>
        Path.Combine(_toolsDirectory, OperatingSystem.IsWindows() ? "ideviceinstaller.exe" : "ideviceinstaller");

    public static string[] DeviceArguments(string udid, DeviceTransport transport) =>
        transport == DeviceTransport.Network ? new[] { "-n", "-u", udid } : new[] { "-u", udid };

    public static Dictionary<string, string> ToolEnvironment(bool netmuxdListening) =>
        netmuxdListening
            ? new Dictionary<string, string> { ["USBMUXD_SOCKET_ADDRESS"] = "127.0.0.1:27016" }
            : new Dictionary<string, string>();

    public static bool ProbeNetmuxd(int port = 27016)
    {
        try
        {
            using var client = new TcpClient();
            var task = client.ConnectAsync(IPAddress.Loopback, port);
            if (!task.Wait(TimeSpan.FromMilliseconds(200))) return false;
            return client.Connected;
        }
        catch
        {
            return false;
        }
    }

    private IReadOnlyDictionary<string, string>? EnvironmentForTools()
    {
        try
        {
            var env = ToolEnvironment(_netmuxdProbe());
            return env.Count == 0 ? null : env;
        }
        catch
        {
            return null;
        }
    }

    public async Task<List<InstalledApp>> InstalledAppsAsync(string udid, DeviceTransport transport, CancellationToken ct = default)
    {
        var arguments = DeviceArguments(udid, transport)
            .Concat(new[]
            {
                "--xml", "--user",
                "-a", "CFBundleIdentifier",
                "-a", "CFBundleShortVersionString",
                "-a", "CFBundleDisplayName",
                "list",
            })
            .ToList();
        ProcessResult result;
        try
        {
            result = await _runner.RunAsync(InstallerPath, arguments, TimeSpan.FromSeconds(30),
                EnvironmentForTools(), null, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            throw new DeviceListException(ErrorText.InstalledListMessage(ex.Message, transport == DeviceTransport.Network));
        }
        if (result.ExitCode != 0)
        {
            var raw = CombineOutput(result);
            throw new DeviceListException(ErrorText.InstalledListMessage(raw, transport == DeviceTransport.Network));
        }
        try
        {
            return InstalledAppsParser.ParseXml(result.Stdout);
        }
        catch
        {
            throw new DeviceListException("Не удалось разобрать список приложений на устройстве.");
        }
    }

    public async Task<string> InstallAsync(string udid, string ipaPath, IReadOnlyList<string> sinfPaths,
        string? metadataPath, DeviceTransport transport, Action<string>? onLine = null, CancellationToken ct = default)
    {
        var candidates = sinfPaths.Count == 0
            ? new string?[] { null }
            : sinfPaths.Select(p => (string?)p).ToArray();
        var network = transport == DeviceTransport.Network;
        var lastLog = "";

        for (var index = 0; index < candidates.Length; index++)
        {
            var sinf = candidates[index];
            var arguments = DeviceArguments(udid, transport).ToList();
            if (sinf != null)
            {
                arguments.Add("-s");
                arguments.Add(sinf);
            }
            if (metadataPath != null)
            {
                arguments.Add("-m");
                arguments.Add(metadataPath);
            }
            arguments.Add("install");
            arguments.Add(ipaPath);

            var log = new StringBuilder();
            var logLock = new object();
            void Collect(string line)
            {
                lock (logLock)
                {
                    if (log.Length < 64 * 1024)
                    {
                        var remaining = 64 * 1024 - log.Length;
                        log.AppendLine(line.Length > remaining ? line[..remaining] : line);
                    }
                }
                onLine?.Invoke(line);
            }

            ProcessResult result;
            try
            {
                result = await _runner.RunAsync(InstallerPath, arguments, null,
                    EnvironmentForTools(), Collect, ct).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                throw;
            }
            catch (Exception ex)
            {
                string raw;
                lock (logLock) raw = log.Length == 0 ? ex.Message : log.ToString().Trim();
                if (index < candidates.Length - 1)
                {
                    lastLog = raw;
                    continue;
                }
                throw new DeviceInstallException(ErrorText.InstallMessage(raw, network), raw);
            }

            string collected;
            lock (logLock) collected = log.ToString().Trim();
            if (result.ExitCode == 0)
                return collected.Length > 0 ? collected : result.Stdout;

            lastLog = collected.Length > 0 ? collected : CombineOutput(result);
            if (index < candidates.Length - 1) continue;
        }
        throw new DeviceInstallException(ErrorText.InstallMessage(lastLog, network), lastLog);
    }

    private static string CombineOutput(ProcessResult result)
    {
        var parts = new[] { result.Stdout.Trim(), result.Stderr.Trim() }.Where(s => s.Length > 0);
        return string.Join("\n", parts);
    }
}
