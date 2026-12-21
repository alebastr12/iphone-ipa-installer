import Foundation
import Testing
@testable import IPAInstallerCore

private func tempStore() -> LibraryStore {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("IPA Installer тест \(UUID().uuidString)")
    return LibraryStore(root: root)
}

@Test func importIPACopiesFilesWritesSinfMetadataAndReloads() async throws {
    let store = tempStore()
    let src = FileManager.default.temporaryDirectory.appendingPathComponent("src-\(UUID().uuidString).ipa")
    try makeIPA(at: src, bundleID: "ru.sberbank.onlineiphone", name: "СберБанк", version: "12.15.0", build: "245", executable: "Sber")
    let meta = try await IPAMetadataReader.read(ipaURL: src)
    let sinfName = try await store.writeSINF(Data("sinf-bytes".utf8), bundleID: meta.bundleID, dsid: "433785804")
    let metaName = try await store.writeMetadata(Data("meta-bytes".utf8), bundleID: meta.bundleID)
    let entry = try await store.importIPA(source: src, metadata: meta, appID: 492224193, accountID: nil, dsid: "433785804",
        sinfFiles: [sinfName], metadataFile: metaName, iconData: Data([0x89, 0x50]), sourceKind: "imazing")
    #expect(entry.fileName == "ru.sberbank.onlineiphone.ipa")
    #expect(entry.appID == 492224193)
    #expect(entry.iconFile == "ru.sberbank.onlineiphone.png")
    #expect(FileManager.default.fileExists(atPath: store.ipaURL(for: entry).path))
    #expect(store.externalSinfURLs(for: entry).map(\.lastPathComponent) == ["ru.sberbank.onlineiphone__433785804.sinf"])
    #expect(store.externalMetadataURL(for: entry)?.lastPathComponent == "ru.sberbank.onlineiphone.plist")
    let loaded = try await LibraryStore(root: store.root).load()
    #expect(loaded["ru.sberbank.onlineiphone"]?.appID == 492224193)
    #expect(loaded["ru.sberbank.onlineiphone"]?.sinfFiles == ["ru.sberbank.onlineiphone__433785804.sinf"])
}

@Test func adoptDownloadedIPAMovesFileAndRemovesTemp() async throws {
    let store = tempStore()
    try FileManager.default.createDirectory(at: store.downloadsDirectory, withIntermediateDirectories: true)
    let tmp = store.downloadsDirectory.appendingPathComponent("downloaded.ipa")
    try makeIPA(at: tmp, bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", build: "248", executable: "SBPay", itemID: 1574648369, embeddedSinf: Data("S".utf8))
    let meta = try await IPAMetadataReader.read(ipaURL: tmp)
    let entry = try await store.adoptDownloadedIPA(tempURL: tmp, metadata: meta, appID: 1574648369, accountID: "acc1")
    #expect(entry.source == "appstore")
    #expect(entry.hasEmbeddedSinf)
    #expect(entry.accountID == "acc1")
    #expect(!FileManager.default.fileExists(atPath: tmp.path))
    #expect(FileManager.default.fileExists(atPath: store.appsDirectory.appendingPathComponent("ru.nspk.sbpay.ipa").path))
}

@Test func rescanFindsOrphanIPAsAndDropsMissing() async throws {
    let store = tempStore()
    try FileManager.default.createDirectory(at: store.appsDirectory, withIntermediateDirectories: true)
    let ipa = store.appsDirectory.appendingPathComponent("com.bscmsc.vsepoluchitsy.ipa")
    try makeIPA(at: ipa, bundleID: "com.bscmsc.vsepoluchitsy", name: "Все просто", version: "17.3.6", build: "6", executable: "Vse")
    let loaded = try await store.load()
    #expect(loaded["com.bscmsc.vsepoluchitsy"]?.source == "scan")
    try FileManager.default.removeItem(at: ipa)
    let after = try await store.load()
    #expect(after["com.bscmsc.vsepoluchitsy"] == nil)
}
