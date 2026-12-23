import Foundation
import Testing
@testable import IPAInstallerCore

@Test func importsIPAsSinfMetaIconsAndMarksDone() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("imazing-\(UUID().uuidString)")
    let lib = base.appendingPathComponent("iMazing/Library")
    let appsDir = lib.appendingPathComponent("Apps")
    let iconsDir = appsDir.appendingPathComponent("Icons")
    try fm.createDirectory(at: iconsDir, withIntermediateDirectories: true)
    let ipaName = "com.mstrike.tnsenergo.ios-136.ipa"
    try makeIPA(at: appsDir.appendingPathComponent(ipaName), bundleID: "com.mstrike.tnsenergo.ios", name: "ТНС энерго", version: "3.1.9", build: "136", executable: "TNS")
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: iconsDir.appendingPathComponent("com.mstrike.tnsenergo.ios-136.png"))
    let plist: [String: Any] = [
        "com.mstrike.tnsenergo.ios": [
            "storeID": 1480386948,
            "bundleName": "ТНС энерго",
            "bundleShortVersion": "3.1.9",
            "Versions": ["136": [
                "bundleShortVersion": "3.1.9",
                "bundleVersion": "136",
                "SINFs": ["433785804": Data("sinf-136".utf8)],
                "iTunesMetadata": Data("meta-136".utf8),
            ] as [String: Any]] as [String: Any],
        ] as [String: Any],
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    try plistData.write(to: lib.appendingPathComponent("Apps.plist"))
    let store = LibraryStore(root: base.appendingPathComponent("AppSupport"))
    let metaFile = base.appendingPathComponent("AppSupport/meta.json")
    try fm.createDirectory(at: metaFile.deletingLastPathComponent(), withIntermediateDirectories: true)

    let res = await ImazingImporter.importIfNeeded(imazingLibrary: lib, store: store, metaFile: metaFile)
    #expect(res == .init(imported: 1, failed: 0))
    let entries = try await store.load()
    let e = try #require(entries["com.mstrike.tnsenergo.ios"])
    #expect(e.appID == 1480386948)
    #expect(e.dsid == "433785804")
    #expect(e.source == "imazing")
    #expect(e.sinfFiles == ["com.mstrike.tnsenergo.ios__433785804.sinf"])
    #expect(try Data(contentsOf: store.sinfsDirectory.appendingPathComponent("com.mstrike.tnsenergo.ios__433785804.sinf")) == Data("sinf-136".utf8))
    #expect(try Data(contentsOf: store.metadataDirectory.appendingPathComponent("com.mstrike.tnsenergo.ios.plist")) == Data("meta-136".utf8))
    #expect(FileManager.default.fileExists(atPath: store.iconsDirectory.appendingPathComponent("com.mstrike.tnsenergo.ios.png").path))
    // второй запуск ничего не делает
    let second = await ImazingImporter.importIfNeeded(imazingLibrary: lib, store: store, metaFile: metaFile)
    #expect(second == nil)
}

@Test func missingImazingLibraryReturnsNilWithoutFlag() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("imazing-\(UUID().uuidString)")
    let store = LibraryStore(root: base)
    let metaFile = base.appendingPathComponent("meta.json")
    let res = await ImazingImporter.importIfNeeded(imazingLibrary: base.appendingPathComponent("nope"), store: store, metaFile: metaFile)
    #expect(res == nil)
    #expect(!FileManager.default.fileExists(atPath: metaFile.path))
}

@Test func importWithCorruptIPADoesNotMarkDoneAndReportsFailure() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("imazing-\(UUID().uuidString)")
    let lib = base.appendingPathComponent("iMazing/Library")
    let appsDir = lib.appendingPathComponent("Apps")
    try fm.createDirectory(at: appsDir, withIntermediateDirectories: true)
    try makeIPA(at: appsDir.appendingPathComponent("com.example.good-1.ipa"), bundleID: "com.example.good", name: "Good", version: "1.0", build: "1", executable: "Good")
    try Data("not a zip".utf8).write(to: appsDir.appendingPathComponent("com.example.broken-1.ipa"))
    let store = LibraryStore(root: base.appendingPathComponent("AppSupport"))
    let metaFile = base.appendingPathComponent("AppSupport/meta.json")
    try fm.createDirectory(at: metaFile.deletingLastPathComponent(), withIntermediateDirectories: true)

    let first = await ImazingImporter.importIfNeeded(imazingLibrary: lib, store: store, metaFile: metaFile)
    #expect(first == .init(imported: 1, failed: 1))
    let entries = try await store.load()
    #expect(entries["com.example.good"] != nil)

    // Флаг не выставлен: при следующем запуске импорт повторится, валидный файл пропустится.
    let second = await ImazingImporter.importIfNeeded(imazingLibrary: lib, store: store, metaFile: metaFile)
    #expect(second == .init(imported: 0, failed: 1))
}
