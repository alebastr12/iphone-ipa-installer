import Foundation
import Testing
@testable import IPAInstallerCore

@Test func artworkURLPicksBestAvailable() {
    let a = #"{"resultCount":1,"results":[{"artworkUrl100":"https://x/100.png","artworkUrl512":"https://x/512.png"}]}"#
    #expect(IconLoader.artworkURL(fromLookupJSON: Data(a.utf8))?.absoluteString == "https://x/512.png")
    let b = #"{"resultCount":1,"results":[{"artworkUrl100":"https://x/100.png"}]}"#
    #expect(IconLoader.artworkURL(fromLookupJSON: Data(b.utf8))?.absoluteString == "https://x/100.png")
    #expect(IconLoader.artworkURL(fromLookupJSON: Data(#"{"resultCount":0,"results":[]}"#.utf8)) == nil)
}

@Test func diagnosticsHasNoSecretsAndListsFacts() {
    let device = DeviceInfo(udid: "U1", name: "iPhone Test", productVersion: "27.2.1", productType: nil, paired: true, usb: true, wireless: false)
    let text = Diagnostics.text(appVersion: "0.1.0", engineVersion: "2.8.1b-webGUI",
                                helpersDirectory: URL(fileURLWithPath: "/Applications/IPA Installer.app/Contents/Helpers"),
                                device: device, installedCount: 159, lastErrors: ["Ошибка установки: iPhone заблокирован"])
    #expect(text.contains("0.1.0")); #expect(text.contains("2.8.1b-webGUI")); #expect(text.contains("iPhone Test")); #expect(text.contains("159"))
    #expect(!text.lowercased().contains("password"))
}

@Test func diagnosticsIncludesDeviceToolsVersion() {
    let text = Diagnostics.text(appVersion: "0.2.0", engineVersion: "2.8.1b-webGUI",
                                helpersDirectory: URL(fileURLWithPath: "/h"), device: nil, installedCount: nil,
                                lastErrors: [], deviceToolsVersion: "ideviceinstaller 1.2.0")
    #expect(text.contains("ideviceinstaller 1.2.0"))
}

@Test func diagnosticsShowsTransportBatteryAccountsAndUnicorn() {
    let device = DeviceInfo(udid: "U1", name: "iPad", productVersion: "27.2", productType: "iPad13,4",
                            paired: true, usb: false, wireless: true, network: true, batteryPercent: 30)
    let text = Diagnostics.text(appVersion: "0.5.0", engineVersion: "2.8.1b-webGUI",
                                helpersDirectory: URL(fileURLWithPath: "/h"), device: device, installedCount: 5,
                                lastErrors: [], unicornCache: "v2.1.4 · libunicorn 2.0 МБ", accountsCount: 2)
    #expect(text.contains("Wi-Fi"))
    #expect(text.contains("30%"))
    #expect(text.contains("Приложений на устройстве: 5"))
    #expect(!text.contains("на iPhone"))
    #expect(text.contains("Кэш Unicorn: v2.1.4 · libunicorn 2.0 МБ"))
    #expect(text.contains("Аккаунтов Apple ID: 2"))
}

@Test func unicornCacheSummaryReadsVersionAndLibrary() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("unicorn-\(UUID().uuidString)")
    let root = base.appendingPathComponent("unicorn")
    let dir = root.appendingPathComponent("2.1.4/abc123")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try Data(count: 2 * 1024 * 1024).write(to: dir.appendingPathComponent("libunicorn.2.dylib"))
    let summary = Diagnostics.unicornCacheSummary(root: root)
    #expect(summary?.contains("2.1.4") == true)
    #expect(summary?.contains("libunicorn") == true)
    #expect(summary?.contains("МБ") == true)

    let empty = base.appendingPathComponent("empty")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    #expect(Diagnostics.unicornCacheSummary(root: empty) == nil)
    #expect(Diagnostics.unicornCacheSummary(root: base.appendingPathComponent("missing")) == nil)
    try? FileManager.default.removeItem(at: base)
}
