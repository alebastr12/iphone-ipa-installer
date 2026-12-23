import Foundation

public actor LibraryStore {
    public nonisolated let root: URL

    public init(root: URL) {
        self.root = root
    }

    public nonisolated var libraryDirectory: URL {
        root.appendingPathComponent("Library", isDirectory: true)
    }
    public nonisolated var appsDirectory: URL {
        libraryDirectory.appendingPathComponent("Apps", isDirectory: true)
    }
    public nonisolated var sinfsDirectory: URL {
        libraryDirectory.appendingPathComponent("Sinfs", isDirectory: true)
    }
    public nonisolated var metadataDirectory: URL {
        libraryDirectory.appendingPathComponent("Metadata", isDirectory: true)
    }
    public nonisolated var iconsDirectory: URL {
        libraryDirectory.appendingPathComponent("Icons", isDirectory: true)
    }
    public nonisolated var downloadsDirectory: URL {
        libraryDirectory.appendingPathComponent(".downloads", isDirectory: true)
    }
    private nonisolated var indexURL: URL {
        libraryDirectory.appendingPathComponent("index.json")
    }

    public nonisolated func ipaURL(for entry: LibraryEntry) -> URL {
        appsDirectory.appendingPathComponent(entry.fileName)
    }

    public nonisolated func externalSinfURLs(for entry: LibraryEntry) -> [URL] {
        entry.sinfFiles.map { sinfsDirectory.appendingPathComponent($0) }
    }

    public nonisolated func externalMetadataURL(for entry: LibraryEntry) -> URL? {
        entry.metadataFile.map { metadataDirectory.appendingPathComponent($0) }
    }

    public func load() async throws -> [String: LibraryEntry] {
        let fm = FileManager.default
        try fm.createDirectory(at: appsDirectory, withIntermediateDirectories: true)

        let persisted = readIndexFromDisk()
        var persistedByFileName: [String: LibraryEntry] = [:]
        for entry in persisted.values where persistedByFileName[entry.fileName] == nil {
            persistedByFileName[entry.fileName] = entry
        }

        let files = ((try? fm.contentsOfDirectory(at: appsDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "ipa" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var result: [String: LibraryEntry] = [:]
        var changed = false

        for file in files {
            let fileName = file.lastPathComponent
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let mtime = (values?.contentModificationDate ?? .distantPast).timeIntervalSince1970

            if let old = persistedByFileName[fileName], old.size == size, abs(old.mtime - mtime) < 0.001,
               result[old.bundleID] == nil, fm.fileExists(atPath: appsDirectory.appendingPathComponent(old.fileName).path) {
                result[old.bundleID] = old
                continue
            }

            let meta: IPAMetadata
            do {
                meta = try await IPAMetadataReader.read(ipaURL: file)
            } catch {
                changed = true
                continue
            }

            var finalURL = file
            let targetName = "\(meta.bundleID).ipa"
            if fileName != targetName {
                let target = appsDirectory.appendingPathComponent(targetName)
                if fm.fileExists(atPath: target.path) || result[meta.bundleID] != nil {
                    // Другой IPA с тем же bundleID уже лежит в библиотеке: не перезаписываем
                    // и не удаляем файлы — дубль просто не индексируется.
                    continue
                }
                try? fm.moveItem(at: file, to: target)
                finalURL = target
            }
            let finalValues = try? finalURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let old = persisted[meta.bundleID] ?? persistedByFileName[fileName]
            let iconName = "\(meta.bundleID).png"
            let iconExists = fm.fileExists(atPath: iconsDirectory.appendingPathComponent(iconName).path)

            let entry = LibraryEntry(
                bundleID: meta.bundleID,
                appID: old?.appID ?? meta.appID,
                name: meta.name,
                version: meta.version,
                build: meta.build,
                executable: meta.executable,
                minimumOS: meta.minimumOS,
                fileName: targetName,
                size: Int64(finalValues?.fileSize ?? 0),
                mtime: (finalValues?.contentModificationDate ?? .distantPast).timeIntervalSince1970,
                iconFile: iconExists ? iconName : old?.iconFile,
                accountID: old?.accountID,
                dsid: old?.dsid,
                sinfFiles: old?.sinfFiles ?? [],
                metadataFile: old?.metadataFile,
                hasEmbeddedSinf: meta.hasEmbeddedSinf,
                source: old?.source ?? "scan",
                addedAt: old?.addedAt ?? Date().timeIntervalSince1970
            )
            result[meta.bundleID] = entry
            changed = true
        }

        if result.count != persisted.count {
            changed = true
        }
        if changed {
            try saveIndex(result)
        }
        return result
    }

    /// Удаляет IPA из библиотеки вместе с его SINF, metadata и иконкой.
    public func removeEntry(bundleID: String) async throws {
        let fm = FileManager.default
        var entries = try await load()
        guard let entry = entries[bundleID] else { return }
        try? fm.removeItem(at: ipaURL(for: entry))
        for sinf in externalSinfURLs(for: entry) {
            try? fm.removeItem(at: sinf)
        }
        if let metadata = externalMetadataURL(for: entry) {
            try? fm.removeItem(at: metadata)
        }
        if let icon = entry.iconFile {
            try? fm.removeItem(at: iconsDirectory.appendingPathComponent(icon))
        }
        entries[bundleID] = nil
        try saveIndex(entries)
    }

    /// Убирает недокачанные/временные файлы из Library/.downloads (например, после
    /// аварийного завершения приложения). Вызывается при старте, когда очередь пуста.
    public func cleanDownloads() {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: downloadsDirectory, includingPropertiesForKeys: nil) else { return }
        for item in items {
            try? fm.removeItem(at: item)
        }
    }

    public func writeSINF(_ data: Data, bundleID: String, dsid: String) throws -> String {
        try FileManager.default.createDirectory(at: sinfsDirectory, withIntermediateDirectories: true)
        let name = "\(bundleID)__\(dsid).sinf"
        try data.write(to: sinfsDirectory.appendingPathComponent(name), options: .atomic)
        return name
    }

    public func writeMetadata(_ data: Data, bundleID: String) throws -> String {
        try FileManager.default.createDirectory(at: metadataDirectory, withIntermediateDirectories: true)
        let name = "\(bundleID).plist"
        try data.write(to: metadataDirectory.appendingPathComponent(name), options: .atomic)
        return name
    }

    public func setIconData(_ data: Data, bundleID: String) throws -> String {
        try FileManager.default.createDirectory(at: iconsDirectory, withIntermediateDirectories: true)
        let name = "\(bundleID).png"
        try data.write(to: iconsDirectory.appendingPathComponent(name), options: .atomic)
        return name
    }

    public func importIPA(source: URL, metadata: IPAMetadata, appID: Int64?, accountID: String?, dsid: String?,
                          sinfFiles: [String], metadataFile: String?, iconData: Data?, sourceKind: String) async throws -> LibraryEntry {
        let fm = FileManager.default
        try fm.createDirectory(at: appsDirectory, withIntermediateDirectories: true)

        let fileName = "\(metadata.bundleID).ipa"
        let target = appsDirectory.appendingPathComponent(fileName)
        if source.standardizedFileURL != target.standardizedFileURL {
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: source, to: target)
        }

        var iconFile: String?
        if let iconData {
            iconFile = try setIconData(iconData, bundleID: metadata.bundleID)
        }

        let attrs = try target.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let entry = LibraryEntry(
            bundleID: metadata.bundleID,
            appID: appID ?? metadata.appID,
            name: metadata.name,
            version: metadata.version,
            build: metadata.build,
            executable: metadata.executable,
            minimumOS: metadata.minimumOS,
            fileName: fileName,
            size: Int64(attrs.fileSize ?? 0),
            mtime: (attrs.contentModificationDate ?? .distantPast).timeIntervalSince1970,
            iconFile: iconFile,
            accountID: accountID,
            dsid: dsid,
            sinfFiles: sinfFiles,
            metadataFile: metadataFile,
            hasEmbeddedSinf: metadata.hasEmbeddedSinf,
            source: sourceKind,
            addedAt: Date().timeIntervalSince1970
        )

        var entries = try await load()
        entries[metadata.bundleID] = entry
        try saveIndex(entries)
        return entry
    }

    public func adoptDownloadedIPA(tempURL: URL, metadata: IPAMetadata, appID: Int64?, accountID: String?) async throws -> LibraryEntry {
        let fm = FileManager.default
        try fm.createDirectory(at: appsDirectory, withIntermediateDirectories: true)

        let fileName = "\(metadata.bundleID).ipa"
        let target = appsDirectory.appendingPathComponent(fileName)
        if tempURL.standardizedFileURL != target.standardizedFileURL {
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.moveItem(at: tempURL, to: target)
        }

        let attrs = try target.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let iconName = "\(metadata.bundleID).png"
        let iconFile = fm.fileExists(atPath: iconsDirectory.appendingPathComponent(iconName).path) ? iconName : nil

        let entry = LibraryEntry(
            bundleID: metadata.bundleID,
            appID: appID ?? metadata.appID,
            name: metadata.name,
            version: metadata.version,
            build: metadata.build,
            executable: metadata.executable,
            minimumOS: metadata.minimumOS,
            fileName: fileName,
            size: Int64(attrs.fileSize ?? 0),
            mtime: (attrs.contentModificationDate ?? .distantPast).timeIntervalSince1970,
            iconFile: iconFile,
            accountID: accountID,
            dsid: nil,
            sinfFiles: [],
            metadataFile: nil,
            hasEmbeddedSinf: metadata.hasEmbeddedSinf,
            source: "appstore",
            addedAt: Date().timeIntervalSince1970
        )

        var entries = try await load()
        entries[metadata.bundleID] = entry
        try saveIndex(entries)
        return entry
    }

    private func readIndexFromDisk() -> [String: LibraryEntry] {
        guard let data = try? Data(contentsOf: indexURL) else { return [:] }
        return (try? JSONDecoder().decode([String: LibraryEntry].self, from: data)) ?? [:]
    }

    private func saveIndex(_ entries: [String: LibraryEntry]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: indexURL, options: .atomic)
    }
}
