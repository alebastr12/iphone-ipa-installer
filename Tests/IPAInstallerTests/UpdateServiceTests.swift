import Foundation
import Testing
@testable import IPAInstallerCore

private let sampleReleaseJSON = #"""
{
  "tag_name": "v0.2.0",
  "name": "IPA Installer 0.2.0",
  "body": "Что нового",
  "html_url": "https://github.com/alebastr12/iphone-ipa-installer/releases/tag/v0.2.0",
  "draft": false,
  "prerelease": false,
  "assets": [
    {"name": "IPAInstaller-0.2.0-arm64.zip", "browser_download_url": "https://example.com/IPAInstaller-0.2.0-arm64.zip", "size": 25000000},
    {"name": "IPAInstaller-0.2.0-arm64.zip.sha256", "browser_download_url": "https://example.com/IPAInstaller-0.2.0-arm64.zip.sha256", "size": 95},
    {"name": "source.tar.gz", "browser_download_url": "https://example.com/source.tar.gz", "size": 100}
  ]
}
"""#

@Test func parseLatestReleasePicksArchiveAndChecksum() throws {
    let release = try UpdateService.parseLatestRelease(data: Data(sampleReleaseJSON.utf8))
    #expect(release.version == "0.2.0")
    #expect(release.tagName == "v0.2.0")
    #expect(release.notes == "Что нового")
    #expect(release.archiveURL.absoluteString == "https://example.com/IPAInstaller-0.2.0-arm64.zip")
    #expect(release.checksumURL?.absoluteString == "https://example.com/IPAInstaller-0.2.0-arm64.zip.sha256")
    #expect(release.archiveSize == 25_000_000)
}

@Test func parseLatestReleaseRejectsGarbageAndPreRelease() {
    #expect(throws: UpdateError.self) { try UpdateService.parseLatestRelease(data: Data("not json".utf8)) }
    let pre = sampleReleaseJSON.replacingOccurrences(of: "\"prerelease\": false", with: "\"prerelease\": true")
    #expect(throws: UpdateError.self) { try UpdateService.parseLatestRelease(data: Data(pre.utf8)) }
}

@Test func parseLatestReleaseThrowsWhenNoMacArchive() {
    let json = #"{"tag_name":"v9.9.9","assets":[{"name":"Other.zip","browser_download_url":"https://example.com/Other.zip"}]}"#
    #expect(throws: UpdateError.noCompatibleAsset) { try UpdateService.parseLatestRelease(data: Data(json.utf8)) }
}

@Test func newerVersionComparison() {
    #expect(UpdateService.isNewer("0.2.0", than: "0.1.1"))
    #expect(UpdateService.isNewer("v0.2.0", than: "v0.1.1"))
    #expect(!UpdateService.isNewer("0.1.1", than: "0.1.1"))
    #expect(!UpdateService.isNewer("0.1.0", than: "0.1.1"))
}

@Test func checksumParsingAndSHA256() throws {
    let digest = String(repeating: "ab", count: 32)
    #expect(UpdateService.parseChecksum("\(digest)  IPAInstaller-0.1.1-arm64.zip\n") == digest)
    #expect(UpdateService.parseChecksum("not-a-checksum") == nil)

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("sha-\(UUID().uuidString).txt")
    try Data("hello".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(try UpdateService.sha256Hex(of: file) == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
}

@Test func installableBundlePathChecks() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("upd-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let app = dir.appendingPathComponent("IPA Installer.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    #expect(UpdateService.isInstallableBundlePath(app))
    #expect(!UpdateService.isInstallableBundlePath(dir.appendingPathComponent("foo.txt")))
    let translocated = URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/123/d/IPA Installer.app")
    #expect(!UpdateService.isInstallableBundlePath(translocated))
}

@Test func helperScriptSwapsBundleAndReopensApp() {
    let script = UpdateService.updateHelperScript()
    #expect(script.contains("kill -0"))
    #expect(script.contains("rm -rf"))
    #expect(script.contains("mv"))
    #expect(script.contains("open"))
}

@Test func helperScriptReplacesBundleAfterProcessExit() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("swap-\(UUID().uuidString)")
    let bin = base.appendingPathComponent("bin")
    try fm.createDirectory(at: bin, withIntermediateDirectories: true)
    let dest = base.appendingPathComponent("Apps/IPA Installer.app")
    let src = base.appendingPathComponent("new/IPA Installer.app")
    try fm.createDirectory(at: dest, withIntermediateDirectories: true)
    try fm.createDirectory(at: src, withIntermediateDirectories: true)
    try Data("old".utf8).write(to: dest.appendingPathComponent("marker"))
    try Data("new".utf8).write(to: src.appendingPathComponent("marker"))
    let opened = base.appendingPathComponent("opened.txt")
    let fakeOpen = bin.appendingPathComponent("open")
    try "#!/bin/sh\necho \"$1\" > \"\(opened.path)\"\n".write(to: fakeOpen, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeOpen.path)

    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["0.4"]
    try sleeper.run()

    let helper = Process()
    helper.executableURL = URL(fileURLWithPath: "/bin/sh")
    helper.arguments = ["-c", UpdateService.updateHelperScript(), "helper", String(sleeper.processIdentifier), dest.path, src.path]
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = bin.path + ":" + (env["PATH"] ?? "/usr/bin:/bin")
    helper.environment = env
    try helper.run()
    helper.waitUntilExit()
    sleeper.waitUntilExit()

    #expect(try String(contentsOf: dest.appendingPathComponent("marker"), encoding: .utf8) == "new")
    #expect(!fm.fileExists(atPath: src.path))
    #expect(try String(contentsOf: opened, encoding: .utf8).contains("IPA Installer.app"))
}

@Test func parseLatestReleaseFromRedirectURLBuildsAssetURLs() throws {
    let final = URL(string: "https://github.com/alebastr12/iphone-ipa-installer/releases/tag/v0.2.1")!
    let release = try UpdateService.parseLatestRelease(finalURL: final)
    #expect(release.version == "0.2.1")
    #expect(release.tagName == "v0.2.1")
    #expect(release.pageURL == final)
    #expect(release.archiveURL.absoluteString == "https://github.com/alebastr12/iphone-ipa-installer/releases/download/v0.2.1/IPAInstaller-0.2.1-arm64.zip")
    #expect(release.checksumURL?.absoluteString == "https://github.com/alebastr12/iphone-ipa-installer/releases/download/v0.2.1/IPAInstaller-0.2.1-arm64.zip.sha256")
}

@Test func parseLatestReleaseFromRedirectURLRejectsWrongPath() {
    #expect(throws: UpdateError.self) {
        try UpdateService.parseLatestRelease(finalURL: URL(string: "https://github.com/alebastr12/iphone-ipa-installer/releases")!)
    }
    #expect(throws: UpdateError.self) {
        try UpdateService.parseLatestRelease(finalURL: URL(string: "https://github.com/alebastr12/iphone-ipa-installer/releases/tag/")!)
    }
}

@Test func httpStatusErrorHasReadableMessage() {
    #expect(UpdateError.httpStatus(403).errorDescription?.contains("403") == true)
}
