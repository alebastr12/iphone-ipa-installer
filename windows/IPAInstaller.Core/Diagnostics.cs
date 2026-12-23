using System.Globalization;

namespace IPAInstaller.Core;

public static class Diagnostics
{
    public static string Text(
        string appVersion,
        string? engineVersion,
        string helpersDirectory,
        string? toolsDirectory,
        DeviceInfo? device,
        int? installedCount,
        int? accountsCount,
        IReadOnlyList<string> lastErrors,
        bool? netmuxdListening = null,
        string? unicornCache = null)
    {
        var lines = new List<string>();
        lines.Add($"{Strings.AppName} {appVersion}");
        lines.Add($"ОС: {Environment.OSVersion} · {(Environment.Is64BitProcess ? "x64" : "x86")}");
        lines.Add($"Движок: {engineVersion ?? "—"}");
        lines.Add($"Helpers: {helpersDirectory}");
        if (!string.IsNullOrEmpty(toolsDirectory))
        {
            var installer = Path.Combine(toolsDirectory, OperatingSystem.IsWindows() ? "ideviceinstaller.exe" : "ideviceinstaller");
            lines.Add($"ideviceinstaller: {(File.Exists(installer) ? installer : "не найден")}");
        }
        if (device != null)
        {
            var version = string.IsNullOrEmpty(device.ProductVersion) ? "" : $" (iOS {device.ProductVersion})";
            var transport = device.Transport == DeviceTransport.Network ? "Wi-Fi" : "USB";
            var battery = device.BatteryPercent is int pct ? $" · заряд {pct}%" : "";
            lines.Add($"Устройство: {device.Name}{version} · {transport}{battery}");
        }
        else
        {
            lines.Add("Устройство: не подключено");
        }
        if (netmuxdListening != null)
            lines.Add($"netmuxd (Wi-Fi): {(netmuxdListening.Value ? "запущен" : "не запущен")}");
        if (installedCount != null)
            lines.Add($"Приложений на устройстве: {installedCount}");
        if (accountsCount != null)
            lines.Add($"Аккаунтов Apple ID: {accountsCount}");
        if (!string.IsNullOrEmpty(unicornCache))
            lines.Add($"Кэш Unicorn: {unicornCache}");
        if (lastErrors.Count > 0)
        {
            lines.Add("Последние ошибки:");
            foreach (var error in lastErrors.Skip(Math.Max(0, lastErrors.Count - 10)))
                lines.Add($"- {error}");
        }
        return string.Join("\n", lines);
    }

    public static string? UnicornCacheSummary(string root)
    {
        try
        {
            if (!Directory.Exists(root)) return null;
            var versions = Directory.EnumerateDirectories(root)
                .Select(Path.GetFileName)
                .Where(n => !string.IsNullOrEmpty(n))
                .OrderBy(n => n, StringComparer.Ordinal)
                .ToList();
            if (versions.Count == 0) return null;
            var versionText = string.Join(", ", versions);
            var dylib = Directory.EnumerateFiles(root, "libunicorn*", SearchOption.AllDirectories).FirstOrDefault();
            if (dylib != null)
            {
                var size = new FileInfo(dylib).Length / (1024.0 * 1024);
                var sizeText = size.ToString("0.0", CultureInfo.InvariantCulture).Replace('.', ',');
                return $"v{versionText} · libunicorn {sizeText} МБ";
            }
            return $"v{versionText} · libunicorn не найден";
        }
        catch
        {
            return null;
        }
    }
}
