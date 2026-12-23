import Foundation
import Testing
@testable import IPAInstallerCore

@Test func readsInfoPlistAndITunesMetadata() async throws {
    let ipa = FileManager.default.temporaryDirectory.appendingPathComponent("meta-\(UUID().uuidString).ipa")
    try makeIPA(at: ipa, bundleID: "ru.nspk.sbpay", name: "СБПэй", version: "1.11.8", build: "248",
                executable: "SBPay", itemID: 1574648369, embeddedSinf: Data("SINF".utf8))
    let m = try await IPAMetadataReader.read(ipaURL: ipa)
    #expect(m.bundleID == "ru.nspk.sbpay")
    #expect(m.name == "СБПэй")
    #expect(m.version == "1.11.8")
    #expect(m.build == "248")
    #expect(m.executable == "SBPay")
    #expect(m.appID == 1574648369)
    #expect(m.hasEmbeddedSinf)
}

@Test func readsImazingStyleIpaWithoutMetadataAndSinf() async throws {
    let ipa = FileManager.default.temporaryDirectory.appendingPathComponent("meta-\(UUID().uuidString).ipa")
    try makeIPA(at: ipa, bundleID: "com.mstrike.tnsenergo.ios", name: "ТНС энерго", version: "3.1.9", build: "136", executable: "TNS")
    let m = try await IPAMetadataReader.read(ipaURL: ipa)
    #expect(m.appID == nil)
    #expect(m.hasEmbeddedSinf == false)
    #expect(m.minimumOS == "14.0")
}
