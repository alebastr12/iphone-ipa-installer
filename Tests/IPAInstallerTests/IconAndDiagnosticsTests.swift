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
