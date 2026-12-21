import Foundation

public struct IPAMetadata: Equatable, Sendable {
    public let bundleID: String
    public let name: String
    public let version: String
    public let build: String
    public let executable: String
    public let minimumOS: String?
    public let appID: Int64?
    public let hasEmbeddedSinf: Bool

    public init(bundleID: String, name: String, version: String, build: String, executable: String,
                minimumOS: String?, appID: Int64?, hasEmbeddedSinf: Bool) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.build = build
        self.executable = executable
        self.minimumOS = minimumOS
        self.appID = appID
        self.hasEmbeddedSinf = hasEmbeddedSinf
    }
}

public enum IPAMetadataError: Error, Equatable {
    case notAnIPA
    case invalidInfoPlist
    case unzipFailed
}

public enum IPAMetadataReader {
    public static func read(ipaURL: URL) async throws -> IPAMetadata {
        let listingData = try runUnzip(["-Z1", ipaURL.path])
        let entries = String(decoding: listingData, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)

        guard let infoEntry = entries.first(where: isTopLevelInfoPlist) else {
            throw IPAMetadataError.notAnIPA
        }
        let appDir = String(infoEntry.dropLast("/Info.plist".count))

        let infoData = try runUnzip(["-p", ipaURL.path, infoEntry])
        guard let info = (try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil)) as? [String: Any] else {
            throw IPAMetadataError.invalidInfoPlist
        }
        guard let bundleID = nonEmpty(info["CFBundleIdentifier"] as? String),
              let executable = nonEmpty(info["CFBundleExecutable"] as? String) else {
            throw IPAMetadataError.invalidInfoPlist
        }

        let name = nonEmpty(info["CFBundleDisplayName"] as? String)
            ?? nonEmpty(info["CFBundleName"] as? String)
            ?? bundleID
        let version = (info["CFBundleShortVersionString"] as? String) ?? "0"
        let build = (info["CFBundleVersion"] as? String) ?? "0"
        let minimumOS = info["MinimumOSVersion"] as? String
        let hasEmbeddedSinf = entries.contains("\(appDir)/SC_Info/\(executable).sinf")

        var appID: Int64?
        if entries.contains("iTunesMetadata.plist"),
           let metaData = try? runUnzip(["-p", ipaURL.path, "iTunesMetadata.plist"]),
           let meta = (try? PropertyListSerialization.propertyList(from: metaData, options: [], format: nil)) as? [String: Any] {
            if let number = meta["itemId"] as? NSNumber {
                appID = number.int64Value
            } else if let string = meta["itemId"] as? String {
                appID = Int64(string)
            }
        }

        return IPAMetadata(bundleID: bundleID, name: name, version: version, build: build,
                           executable: executable, minimumOS: minimumOS, appID: appID,
                           hasEmbeddedSinf: hasEmbeddedSinf)
    }

    private static func isTopLevelInfoPlist(_ entry: String) -> Bool {
        let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 3 && parts[0] == "Payload" && parts[1].hasSuffix(".app") && parts[2] == "Info.plist"
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func runUnzip(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        do {
            try process.run()
        } catch {
            throw IPAMetadataError.unzipFailed
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        _ = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw IPAMetadataError.unzipFailed
        }
        return data
    }
}
