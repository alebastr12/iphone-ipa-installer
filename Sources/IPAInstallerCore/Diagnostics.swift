import Foundation

public enum Diagnostics {
    public static func text(appVersion: String, engineVersion: String?, helpersDirectory: URL,
                            device: DeviceInfo?, installedCount: Int?, lastErrors: [String],
                            deviceToolsVersion: String? = nil) -> String {
        var lines: [String] = []
        lines.append("IPA Installer \(appVersion)")
        lines.append("Движок: \(engineVersion ?? "—")")
        if let deviceToolsVersion, !deviceToolsVersion.isEmpty {
            lines.append("ideviceinstaller: \(deviceToolsVersion)")
        }
        lines.append("Helpers: \(helpersDirectory.path)")
        if let device {
            let version = device.productVersion.map { " (iOS \($0))" } ?? ""
            lines.append("Устройство: \(device.name)\(version)")
        } else {
            lines.append("Устройство: не подключено")
        }
        if let installedCount {
            lines.append("Приложений на iPhone: \(installedCount)")
        }
        if !lastErrors.isEmpty {
            lines.append("Последние ошибки:")
            for error in lastErrors.suffix(10) {
                lines.append("- \(error)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
