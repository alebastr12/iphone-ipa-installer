import Foundation
import Testing
@testable import IPAInstallerCore

private let sampleLookupXml = """
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>com.installed.app</key>
  <dict>
    <key>CFBundleIdentifier</key><string>com.installed.app</string>
    <key>CFBundleDisplayName</key><string>Installed</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
  </dict>
  <key>com.offloaded.app</key>
  <dict>
    <key>CFBundleIdentifier</key><string>com.offloaded.app</string>
    <key>CFBundleDisplayName</key><string>Offloaded App</string>
    <key>IsPlaceholder</key><true/>
    <key>IsDemotedApp</key><true/>
  </dict>
  <key>com.offloaded.only</key>
  <dict>
    <key>CFBundleIdentifier</key><string>com.offloaded.only</string>
    <key>CFBundleName</key><string>Only Offloaded</string>
    <key>IsPlaceholder</key><true/>
  </dict>
</dict>
</plist>
"""

@Test func offloadedParserKeepsOnlyPlaceholders() throws {
    let apps = try OffloadedAppsParser.parse(xmlData: Data(sampleLookupXml.utf8))
    #expect(apps.count == 2)
    #expect(apps.contains { $0.bundleID == "com.offloaded.app" && $0.name == "Offloaded App" && $0.isPlaceholder && $0.isDemotedApp })
    #expect(apps.contains { $0.bundleID == "com.offloaded.only" && $0.name == "Only Offloaded" && $0.isPlaceholder && !$0.isDemotedApp })
    #expect(!apps.contains { $0.bundleID == "com.installed.app" })
}

@Test func recoveryPlannerMatchesLibraryHiddenAndStoreAvailability() {
    let appLib = OffloadedApp(bundleID: "com.lib", name: "Lib", version: nil, isPlaceholder: true, isDemotedApp: false)
    let appHidden = OffloadedApp(bundleID: "com.hidden", name: "Скрытое приложение", version: nil, isPlaceholder: true, isDemotedApp: false)
    let appActive = OffloadedApp(bundleID: "com.active", name: "Active", version: nil, isPlaceholder: true, isDemotedApp: false)
    let appGone = OffloadedApp(bundleID: "com.gone", name: "Gone", version: nil, isPlaceholder: true, isDemotedApp: false)
    let appAvailable = OffloadedApp(bundleID: "com.avail", name: "Avail", version: nil, isPlaceholder: true, isDemotedApp: false)

    let hiddenPurchase = PurchaseItem(appId: 10, bundleId: "", name: "Скрытое  приложение", version: nil,
                                      purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
    let activePurchase = PurchaseItem(appId: 11, bundleId: "com.active", name: "Active", version: "1.0",
                                      purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: false)
    let accounts = [AccountPurchases(accountID: "acc", email: "a@example.com", purchases: [hiddenPurchase, activePurchase])]
    let libEntry = LibraryEntry(bundleID: "com.lib", appID: 5, name: "Lib", version: "2.0", build: "1", executable: "Lib",
                                minimumOS: nil, fileName: "com.lib.ipa", size: 1, mtime: 1, iconFile: nil, accountID: nil,
                                dsid: nil, sinfFiles: [], metadataFile: nil, hasEmbeddedSinf: false, source: "imazing", addedAt: 1)
    let library = ["com.lib": libEntry]
    let availability = ["com.gone": false, "com.avail": true]

    let candidates = RecoveryPlanner.selectRemoved(apps: [appLib, appHidden, appActive, appGone, appAvailable],
                                                   accounts: accounts, library: library, availability: availability)
    let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.app.bundleID, $0) })
    #expect(candidates.count == 3)
    #expect(byID["com.lib"]?.source == .library)
    #expect(byID["com.lib"]?.libraryEntry?.version == "2.0")
    #expect(byID["com.hidden"]?.source == .purchase)
    #expect(byID["com.hidden"]?.purchase?.appId == 10)
    #expect(byID["com.hidden"]?.accountID == "acc")
    #expect(byID["com.hidden"]?.accountEmail == "a@example.com")
    #expect(byID["com.gone"]?.source == RecoverySource.none)
    #expect(byID["com.active"] == nil)
    #expect(byID["com.avail"] == nil)

    #expect(RecoveryPlanner.needsStoreLookup(app: appGone, accounts: accounts, library: library))
    #expect(!RecoveryPlanner.needsStoreLookup(app: appHidden, accounts: accounts, library: library))
    #expect(!RecoveryPlanner.needsStoreLookup(app: appLib, accounts: accounts, library: library))
    #expect(!RecoveryPlanner.needsStoreLookup(app: appActive, accounts: accounts, library: library))
}

@Test func fuzzyHiddenPurchaseNameMatching() {
    let cases: [(String, String)] = [
        ("Лента", "ЛЕНТА・заказать продукты на дом"),
        ("Okko", "Okko: прямой эфир и телеканалы"),
        ("СберМаркет", "СберМаркет: Доставка продуктов"),
        ("Пассажирам", "РЖД Пассажирам: билеты; вокзал"),
        ("БКС", "БКС Мир инвестиций - трейдинг"),
        ("Чайная", "Чайная церемония"),
    ]
    for (appName, purchaseName) in cases {
        #expect(RecoveryPlanner.nameMatchScore(appName, purchaseName) >= 600)
        let app = OffloadedApp(bundleID: "com.example.\(appName)", name: appName, version: nil,
                               isPlaceholder: true, isDemotedApp: false)
        let hidden = PurchaseItem(appId: 77, bundleId: "", name: purchaseName, version: nil,
                                  purchaseDate: nil, platforms: ["iphone"], hiddenFromStorefront: true)
        let accounts = [AccountPurchases(accountID: "acc", email: "a@example.com", purchases: [hidden])]
        let candidate = RecoveryPlanner.classify(app: app, accounts: accounts, library: [:], storeAvailable: false)
        #expect(candidate.isRemovedFromStore)
        #expect(candidate.source == .purchase)
        #expect(candidate.purchase?.appId == 77)
    }
    #expect(RecoveryPlanner.nameMatchScore("CraftT", "Совсем другое") == 0)
    #expect(RecoveryPlanner.nameMatchScore("Okko", "Okko") == 1000)
}

@Test func storeAvailabilityParsesResultCount() {
    let present = Data(#"{"resultCount":1,"results":[{"trackName":"X"}]}"#.utf8)
    let removed = Data(#"{"resultCount":0,"results":[]}"#.utf8)
    #expect(StoreAvailability.parseLookupResultCount(present) == true)
    #expect(StoreAvailability.parseLookupResultCount(removed) == false)
    #expect(StoreAvailability.parseLookupResultCount(Data("bad".utf8)) == nil)
}


@Test func realDevicePlaceholdersThroughService() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let helpers = env["IPA_REAL_HELPERS"], let udid = env["IPA_REAL_UDID"] else { return }
    let device = DeviceInfo(udid: udid, name: "iPhone", productVersion: nil, productType: nil,
                            paired: true, usb: true, wireless: false)
    let apps = try await OffloadedAppsService.list(device: device, helpersDirectory: URL(fileURLWithPath: helpers, isDirectory: true))
    #expect(apps.count > 0)
}
