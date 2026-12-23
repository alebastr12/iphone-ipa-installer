import Foundation

public struct InstallProgressParser: Sendable {
    public private(set) var sawComplete = false

    public init() {}

    public mutating func consume(line: String) -> (progress: Double, stage: String)? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "Install: Complete" {
            sawComplete = true
            return (1.0, "Complete")
        }
        guard trimmed.hasPrefix("Install:"), trimmed.hasSuffix("%)"), let open = trimmed.lastIndex(of: "(") else {
            return nil
        }
        let stageStart = trimmed.index(trimmed.startIndex, offsetBy: "Install:".count)
        guard stageStart <= open else { return nil }
        let stage = trimmed[stageStart..<open].trimmingCharacters(in: .whitespaces)
        let numberStart = trimmed.index(after: open)
        let numberEnd = trimmed.index(trimmed.endIndex, offsetBy: -2)
        guard numberStart < numberEnd, let percent = Int(trimmed[numberStart..<numberEnd]) else {
            return nil
        }
        return (Double(percent) / 100.0, stage)
    }
}

public struct DeviceInstallError: Error, Equatable, LocalizedError, Sendable {
    public let message: String
    public let log: String

    public init(message: String, log: String) {
        self.message = message
        self.log = log
    }

    public var errorDescription: String? { message }
}

public struct DeviceListError: Error, Equatable, LocalizedError, Sendable {
    public let message: String

    public init(message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

public protocol DeviceServiceProtocol: Sendable {
    func installedApps(udid: String, transport: DeviceTransport) async throws -> [InstalledApp]
    func install(udid: String, ipaURL: URL, sinfURLs: [URL], metadataURL: URL?,
                 transport: DeviceTransport, onLine: (@Sendable (String) -> Void)?) async throws -> String
}

public struct DeviceService: DeviceServiceProtocol {
    private let runner: any ProcessRunning
    private let toolsDirectory: URL

    public init(runner: any ProcessRunning, toolsDirectory: URL) {
        self.runner = runner
        self.toolsDirectory = toolsDirectory
    }

    private var installerURL: URL {
        toolsDirectory.appendingPathComponent("ideviceinstaller")
    }

    private func deviceArguments(udid: String, transport: DeviceTransport) -> [String] {
        transport == .network ? ["-n", "-u", udid] : ["-u", udid]
    }

    public func installedApps(udid: String, transport: DeviceTransport = .usb) async throws -> [InstalledApp] {
        let arguments = deviceArguments(udid: udid, transport: transport) + [
            "--json",
            "-a", "CFBundleIdentifier",
            "-a", "CFBundleShortVersionString",
            "-a", "CFBundleDisplayName",
            "list", "--user",
        ]
        let result: ProcessResult
        do {
            result = try await runner.run(executable: installerURL, arguments: arguments, timeout: 30, onLine: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DeviceListError(message: ErrorText.installedListMessage(for: "\(error)", network: transport == .network))
        }
        guard result.exitCode == 0 else {
            let raw = combinedOutput(result)
            throw DeviceListError(message: ErrorText.installedListMessage(for: raw, network: transport == .network))
        }
        struct Row: Decodable {
            let CFBundleIdentifier: String?
            let CFBundleShortVersionString: String?
            let CFBundleDisplayName: String?
        }
        let rows: [Row]
        do {
            rows = try JSONDecoder().decode([Row].self, from: Data(result.stdout.utf8))
        } catch {
            throw DeviceListError(message: "Не удалось разобрать список приложений на устройстве.")
        }
        return rows.compactMap { row in
            guard let bundleID = row.CFBundleIdentifier, !bundleID.isEmpty,
                  let version = row.CFBundleShortVersionString, !version.isEmpty else { return nil }
            return InstalledApp(bundleID: bundleID, version: version, displayName: row.CFBundleDisplayName)
        }
    }

    public func install(udid: String, ipaURL: URL, sinfURLs: [URL], metadataURL: URL?,
                        transport: DeviceTransport = .usb,
                        onLine: (@Sendable (String) -> Void)?) async throws -> String {
        let candidates: [URL?] = sinfURLs.isEmpty ? [nil] : sinfURLs.map { Optional($0) }
        var lastLog = ""

        for (index, sinf) in candidates.enumerated() {
            var arguments = deviceArguments(udid: udid, transport: transport) + ["install"]
            if let sinf { arguments += ["-s", sinf.path] }
            if let metadataURL { arguments += ["-m", metadataURL.path] }
            arguments.append(ipaURL.path)

            let collector = LogCollector()
            let result: ProcessResult
            do {
                result = try await runner.run(executable: installerURL, arguments: arguments, timeout: nil, onLine: { line in
                    collector.add(line.text)
                    onLine?(line.text)
                })
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let log = collector.text()
                let raw = log.isEmpty ? "\(error)" : log
                if index < candidates.count - 1 {
                    lastLog = raw
                    continue
                }
                throw DeviceInstallError(message: ErrorText.installMessage(for: raw, network: transport == .network), log: raw)
            }

            let log = collector.text()
            if result.exitCode == 0 {
                return log.isEmpty ? result.stdout : log
            }
            lastLog = log.isEmpty ? combinedOutput(result) : log
            if index < candidates.count - 1 { continue }
        }
        throw DeviceInstallError(message: ErrorText.installMessage(for: lastLog, network: transport == .network), log: lastLog)
    }

    private func combinedOutput(_ result: ProcessResult) -> String {
        [result.stdout, result.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

private final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private var totalBytes = 0
    private let limitBytes = 64 * 1024

    func add(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        guard totalBytes < limitBytes else { return }
        let remaining = limitBytes - totalBytes
        var text = line
        if text.utf8.count > remaining {
            // Обрезаем по границе символа, укладываясь в remaining байт UTF-8.
            var bytes = 0
            var cut = text.startIndex
            var index = text.startIndex
            while index < text.endIndex {
                let next = text.index(after: index)
                let charBytes = text[index..<next].utf8.count
                if bytes + charBytes > remaining { break }
                bytes += charBytes
                cut = next
                index = next
            }
            text = String(text[..<cut])
        }
        lines.append(text)
        totalBytes += text.utf8.count + 1
    }

    func text() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}
