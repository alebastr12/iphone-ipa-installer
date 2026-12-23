import Foundation

public struct ImportMeta: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var imazingImportDone: Bool

    public init(schemaVersion: Int = 1, imazingImportDone: Bool = false) {
        self.schemaVersion = schemaVersion
        self.imazingImportDone = imazingImportDone
    }
}

public enum ImazingImporter {
    public static let defaultImazingLibrary = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Application Support/iMazing/Library", isDirectory: true)

    public struct Result: Equatable, Sendable {
        public let imported: Int
        public let failed: Int

        public init(imported: Int, failed: Int) {
            self.imported = imported
            self.failed = failed
        }
    }

    public static func importIfNeeded(imazingLibrary: URL, store: LibraryStore, metaFile: URL) async -> Result? {
        let fm = FileManager.default

        var meta = (try? Data(contentsOf: metaFile))
            .flatMap { try? JSONDecoder().decode(ImportMeta.self, from: $0) } ?? ImportMeta()
        if meta.imazingImportDone { return nil }

        let appsDir = imazingLibrary.appendingPathComponent("Apps", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: appsDir.path, isDirectory: &isDir), isDir.boolValue else { return nil }

        var appsInfo: [String: [String: Any]] = [:]
        if let data = try? Data(contentsOf: imazingLibrary.appendingPathComponent("Apps.plist")),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
           let dict = plist as? [String: Any] {
            for (key, value) in dict {
                if let info = value as? [String: Any] { appsInfo[key] = info }
            }
        }
        let knownBundleIDs = appsInfo.keys.sorted { $0.count > $1.count }

        let ipaFiles = ((try? fm.contentsOfDirectory(at: appsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "ipa" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        let iconsDir = appsDir.appendingPathComponent("Icons", isDirectory: true)
        let iconFiles = (try? fm.contentsOfDirectory(atPath: iconsDir.path)) ?? []

        var imported = 0
        var failed = 0

        for file in ipaFiles {
            do {
                let fileName = file.lastPathComponent
                var nameBundleID: String?
                var nameBuild: String?
                for known in knownBundleIDs {
                    let prefix = known + "-"
                    if fileName.hasPrefix(prefix) && fileName.hasSuffix(".ipa") {
                        nameBundleID = known
                        nameBuild = String(fileName.dropFirst(prefix.count).dropLast(".ipa".count))
                        break
                    }
                }

                let metadata = try await IPAMetadataReader.read(ipaURL: file)
                let bundleID = nameBundleID ?? metadata.bundleID
                let info = appsInfo[bundleID]
                let appID: Int64? = (info?["storeID"] as? NSNumber)?.int64Value
                    ?? (info?["storeID"] as? Int).map { Int64($0) }

                var versions: [String: [String: Any]] = [:]
                if let rawVersions = info?["Versions"] as? [String: Any] {
                    for (key, value) in rawVersions {
                        if let entry = value as? [String: Any] { versions[key] = entry }
                    }
                }
                var versionEntry: [String: Any]?
                if let nameBuild, let exact = versions[nameBuild] {
                    versionEntry = exact
                } else {
                    versionEntry = versions.values.first { ($0["bundleShortVersion"] as? String) == metadata.version }
                }

                var sinfFiles: [String] = []
                var firstDsid: String?
                if let rawSinfs = versionEntry?["SINFs"] as? [String: Any] {
                    for dsid in rawSinfs.keys.sorted() {
                        if let data = rawSinfs[dsid] as? Data {
                            let name = try await store.writeSINF(data, bundleID: bundleID, dsid: dsid)
                            sinfFiles.append(name)
                            if firstDsid == nil { firstDsid = dsid }
                        }
                    }
                }

                var metadataFile: String?
                if let metaData = versionEntry?["iTunesMetadata"] as? Data {
                    metadataFile = try await store.writeMetadata(metaData, bundleID: bundleID)
                }

                var iconData: Data?
                let exactIcon = iconFiles.first { $0 == "\(bundleID)-\(nameBuild ?? "").png" }
                if let exactIcon, let data = try? Data(contentsOf: iconsDir.appendingPathComponent(exactIcon)) {
                    iconData = data
                } else if let anyIcon = iconFiles.filter({ $0.hasPrefix(bundleID + "-") && $0.hasSuffix(".png") }).sorted().last,
                          let data = try? Data(contentsOf: iconsDir.appendingPathComponent(anyIcon)) {
                    iconData = data
                }

                let target = store.appsDirectory.appendingPathComponent("\(bundleID).ipa")
                if let targetDate = try? target.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   let sourceDate = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   targetDate >= sourceDate {
                    continue
                }

                _ = try await store.importIPA(source: file, metadata: metadata, appID: appID, accountID: nil,
                                              dsid: firstDsid, sinfFiles: sinfFiles, metadataFile: metadataFile,
                                              iconData: iconData, sourceKind: "imazing")
                imported += 1
            } catch {
                failed += 1
            }
        }

        meta.schemaVersion = 1
        // Флаг «импорт завершён» ставим только при полном успехе: если часть файлов не
        // прочиталась, при следующем запуске импорт повторится (уже импортированные IPA
        // пропускаются по mtime), а пользователь увидит предупреждение.
        if failed == 0 {
            meta.imazingImportDone = true
        }
        if let data = try? JSONEncoder().encode(meta) {
            try? fm.createDirectory(at: metaFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: metaFile, options: .atomic)
        }
        return Result(imported: imported, failed: failed)
    }
}
