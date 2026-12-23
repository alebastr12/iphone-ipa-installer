import Foundation

public enum Diagnostics {
    public static func text(appVersion: String, engineVersion: String?, helpersDirectory: URL,
                            device: DeviceInfo?, installedCount: Int?, lastErrors: [String],
                            deviceToolsVersion: String? = nil, unicornCache: String? = nil,
                            accountsCount: Int? = nil) -> String {
        var lines: [String] = []
        lines.append("IPA Installer \(appVersion)")
        lines.append("Движок: \(engineVersion ?? "—")")
        if let deviceToolsVersion, !deviceToolsVersion.isEmpty {
            lines.append("ideviceinstaller: \(deviceToolsVersion)")
        }
        lines.append("Helpers: \(helpersDirectory.path)")
        if let device {
            let version = device.productVersion.map { " (iOS \($0))" } ?? ""
            let transport = device.transport == .network ? "Wi-Fi" : "USB"
            let battery = device.batteryPercent.map { " · заряд \($0)%" } ?? ""
            lines.append("Устройство: \(device.name)\(version) · \(transport)\(battery)")
        } else {
            lines.append("Устройство: не подключено")
        }
        if let installedCount {
            lines.append("Приложений на устройстве: \(installedCount)")
        }
        if let accountsCount {
            lines.append("Аккаунтов Apple ID: \(accountsCount)")
        }
        if let unicornCache, !unicornCache.isEmpty {
            lines.append("Кэш Unicorn: \(unicornCache)")
        }
        if !lastErrors.isEmpty {
            lines.append("Последние ошибки:")
            for error in lastErrors.suffix(10) {
                lines.append("- \(error)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Краткая сводка о кэше `~/Library/Caches/ipatool/unicorn`
    /// (версия и наличие/размер libunicorn) — для диагностики проблем загрузки IPA.
    public static func unicornCacheSummary(root: URL) -> String? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ) else { return nil }
        let versions = entries.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        guard !versions.isEmpty else { return nil }

        var dylib: URL?
        for version in versions {
            if let enumerator = fm.enumerator(
                at: version, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
            ) {
                while let file = enumerator.nextObject() as? URL {
                    if file.lastPathComponent.hasPrefix("libunicorn") && file.pathExtension == "dylib" {
                        dylib = file
                        break
                    }
                }
            }
            if dylib != nil { break }
        }

        let versionText = versions.map(\.lastPathComponent).sorted().joined(separator: ", ")
        if let dylib,
           let attributes = try? fm.attributesOfItem(atPath: dylib.path),
           let size = attributes[.size] as? Int64 {
            let megabytes = Double(size) / 1_048_576.0
            let sizeText = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), megabytes)
            return "v\(versionText) · libunicorn \(sizeText) МБ"
        }
        return "v\(versionText) · libunicorn не найден"
    }
}
